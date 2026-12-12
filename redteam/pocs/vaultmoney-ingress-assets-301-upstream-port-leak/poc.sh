#!/usr/bin/env bash
# ingress 静态前缀「无尾斜杠 301」泄露上游容器端口 + 明文回源协议
# 用法：bash ingress_assets_port_leak.sh <HOST> <INGRESS_IP> [第二个vhost ...]
# 例：  bash ingress_assets_port_leak.sh client.example.com 203.0.113.10 admin.example.com
set -u
HOST="${1:?usage: $0 <host> <ingress_ip> [host2 ...]}"
IP="${2:?need ingress ip}"
shift 2
EXTRA=("$@")
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36'
C=(curl -sk --noproxy '*' -A "$UA" -m 20)

probe() {  # $1=host
  local h="$1"
  echo "===== $h @ $IP ====="
  # 0) SPA 兜底基线
  "${C[@]}" --resolve "$h:443:$IP" -o /dev/null \
      -w 'base  /zzz-random  %{http_code} %{size_download}B\n' \
      "https://$h/zzz-noprefix-9f3a2c"

  # 1) 主判据：无尾斜杠
  echo '--- GET /assets (no trailing slash)'
  "${C[@]}" --resolve "$h:443:$IP" -D - -o /dev/null "https://$h/assets" \
    | tr -d '\r' | grep -Ei '^(HTTP/|location:|server:|strict-transport-security:|access-control-allow-)'

  # 2) 双证据：带尾斜杠应落到 openresty 403
  echo '--- GET /assets/ (trailing slash)'
  "${C[@]}" --resolve "$h:443:$IP" -D - "https://$h/assets/" -o body.$(echo "$h"|tr '/:.' '___') \
    | tr -d '\r' | grep -Ei '^(HTTP/|server:|content-length:)'
  grep -qi openresty body.$(echo "$h"|tr '/:.' '___') && echo '[+] upstream = openresty'

  # 3) Host 注入对照：Location 是否随 Host 变化（变则不是纯端口泄露）
  echo '--- Host injection control'
  "${C[@]}" --resolve "$h:443:$IP" -H 'Host: attacker.example' -D - -o /dev/null \
      "https://$h/assets" | tr -d '\r' | grep -Ei '^(HTTP/|location:)' | sed 's/^/  /'
}

probe "$HOST"
for h in "${EXTRA[@]:-}"; do [ -n "$h" ] && probe "$h"; done

cat <<'NOTES'
判据（四条全中才成立）：
  1. GET /<prefix> 无尾斜杠 → 301，Location = http://<host>:<非443端口>/<prefix>/
  2. GET /<prefix>/ 带尾斜杠 → 非 SPA 的后端特征（403 + openresty 错误页 / 后端 JSON 错误体）
  3. 随机前缀 → SPA index（200 + 固定体积），与 1 的指纹分叉，排除 catch-all
  4. Host 注入时 Location 不随 Host 变化 → 只是固定泄露上游端口，不是开放重定向
影响：泄露上游容器内部端口与「TLS 只在 ingress 终止、回源明文」的事实；不构成数据访问。
后续：用该端口去比对该 ingress 所在网段/同 IP 的暴露面；若容器端口同时对外监听，可直接绕过边缘鉴权与限流。
NOTES