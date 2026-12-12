#!/usr/bin/env bash
# node_exporter(9100) + cert-manager controller(8080) metrics 未授权暴露 采集/判定脚本
# 用法: bash node_exporter_certmanager_metrics_unauth.sh <TARGET_IP>
set -u
IP="${1:?usage: $0 <target_ip>}"
OUT="./metrics_${IP//./_}"
mkdir -p "$OUT"

# 0) 去掉本机代理 —— 这类判定最大的假阴性来源
unset http_proxy https_proxy all_proxy HTTP_PROXY HTTPS_PROXY ALL_PROXY NODE_USE_ENV_PROXY 2>/dev/null
C=(curl -sS --noproxy '*' --max-time 20)

echo "=== [0] 端口存活 + 阴性对照 ==="
"${C[@]}" -o /dev/null -w '9100 %{http_code} %{size_download} bytes\n' "http://$IP:9100/metrics"
"${C[@]}" -o /dev/null -w '8080 %{http_code} %{size_download} bytes\n' "http://$IP:8080/metrics"
"${C[@]}" -m 5 -o /dev/null -w '随机高位端口 %{http_code}（期望 000=拒绝连接，证明不是全端口兜底）\n' "http://$IP:32750/"
"${C[@]}" -o /dev/null -w '9100 随机路径 %{http_code}（应非 200）\n' "http://$IP:9100/$(head -c6 /dev/urandom | od -An -tx1 | tr -d ' \n')"

echo "=== [1] node_exporter 采集 ==="
"${C[@]}" "http://$IP:9100/metrics" -o "$OUT/node_exporter.txt"
wc -c "$OUT/node_exporter.txt"
grep -m1 '^node_exporter_build_info' "$OUT/node_exporter.txt"
grep -m1 '^node_uname_info'          "$OUT/node_exporter.txt"
grep -m1 '^node_filesystem_size_bytes{device="/dev/sda1"' "$OUT/node_exporter.txt"
echo -n 'containerd sandbox 数: '
grep -oE 'sandboxes/[0-9a-f]{64}' "$OUT/node_exporter.txt" | sort -u | wc -l
grep -oE 'mountpoint="/run/k3s/containerd/io\.containerd\.grpc\.v1\.cri/sandboxes/[0-9a-f]{64}/shm"' \
  "$OUT/node_exporter.txt" | sort -u | head -5

echo "=== [2] cert-manager controller 采集 ==="
"${C[@]}" "http://$IP:8080/metrics" -o "$OUT/cert_manager.txt"
wc -l "$OUT/cert_manager.txt"
grep -m3 -E '^# (HELP|TYPE) (certwatcher_|controller_|rest_client_)' "$OUT/cert_manager.txt"
grep -m3 -E 'host="10\.[0-9]+\.[0-9]+\.[0-9]+:[0-9]+"' "$OUT/cert_manager.txt"   # apiserver ClusterIP
head -3 "$OUT/cert_manager.txt"

# 判据汇总（三条同时成立即命中）
#   1) 9100/metrics 200 + Prometheus 文本 + node_uname_info/node_exporter_build_info
#   2) 8080/metrics 200 + cert-manager 指标家族（certwatcher_/controller_/rest_client_）
#   3) 阴性对照端口 curl(7)，随机路径非 200
# 拿到后的用法：
#   - nodename + release → 内核 CVE / 主机指纹匹配，主机名可做跨资产关联
#   - sandboxes/<64hex> → containerd sandbox ID，与集群侧容器一一对应，横向时用于定位 Pod
#   - host="10.43.0.1:443" → k3s 默认 apiserver ClusterIP，集群内网直接坐标