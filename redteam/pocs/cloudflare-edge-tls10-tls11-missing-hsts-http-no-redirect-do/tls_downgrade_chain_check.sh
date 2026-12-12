#!/usr/bin/env bash
# 目标：<HOST>（TLS 终结在 Cloudflare/CDN 后），验证「低版本 TLS + 无 HSTS + 明文不回跳」降级链
# 前置：openssl 3.x、nmap、curl；有本地代理时全部 --noproxy '*'
set -u
HOST="${1:?usage: $0 <host>}"
EDGE_IPS=$(dig +short "$HOST" | grep -E '^[0-9.]+$' | head -2)
[ -z "$EDGE_IPS" ] && { echo "[-] 取不到边缘 IP，检查 DNS/代理"; exit 1; }

echo "=== 0. 边缘 IP ==="; echo "$EDGE_IPS"

for IP in $EDGE_IPS; do
  echo "=== [$IP] TLS1.0 ==="
  openssl s_client -connect "$IP":443 -servername "$HOST" -tls1 \
    -cipher 'DEFAULT:@SECLEVEL=0' </dev/null 2>&1 | grep -E 'New,|Protocol|alert|failure'
  echo "=== [$IP] TLS1.1 ==="
  openssl s_client -connect "$IP":443 -servername "$HOST" -tls1_1 \
    -cipher 'DEFAULT:@SECLEVEL=0' </dev/null 2>&1 | grep -E 'New,|Protocol|alert|failure'
done

echo "=== 1. nmap 独立复核 ==="
nmap -Pn -p 443 --script ssl-enum-ciphers "$HOST" | sed -n '/TLSv1\.0/,/TLSv1\.2/p'

echo "=== 2. HSTS（判据：无 strict-transport-security 即未启用）==="
curl -sS --noproxy '*' -D - -o /dev/null "https://$HOST/" | grep -i -E '^HTTP/|strict-transport-security' || true

echo "=== 3. 明文 80（判据：200 且无 Location 即明文直达业务页）==="
curl -sS --noproxy '*' -D - -o /dev/null "http://$HOST/" | grep -i -E '^HTTP/|^location' || true

echo "=== 判定 ==="
echo "TLS1.0/1.1 协商成功 + HTTPS 无 HSTS + HTTP 200 无跳转 => 降级链成立（medium）"
echo "任一环节为阴性（alert protocol version / 有 HSTS / 301 跳 https）=> 该环不成立，按实际降级"
