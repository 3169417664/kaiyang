#!/bin/bash
# 用法: ./vercel_dangling.sh next.geckoterminal.xyz
H=$1
echo "[1] 公网解析(看是否 CF 代理):"
dig +short A $H @1.1.1.1
dig +short CNAME $H @1.1.1.1
echo "[2] HTTP 指纹:"
curl -s -D - -o /dev/null "https://$H/" | grep -iE 'HTTP/|x-vercel|server:|cf-cache-status'
echo "[3] 直连 Vercel 边缘按 SNI 取证书(关键判据):"
dig +short A cname.vercel-dns.com @1.1.1.1 | head -5
for ip in $(dig +short A cname.vercel-dns.com @1.1.1.1); do
  echo "--- $ip"
  echo | timeout 12 openssl s_client -connect $ip:443 -servername $H 2>/dev/null \
    | openssl x509 -noout -subject -issuer -dates 2>/dev/null
done
echo "[4] 对照(随机 SNI 应无证书):"
echo | timeout 12 openssl s_client -connect $(dig +short A cname.vercel-dns.com @1.1.1.1 | head -1):443 -servername zzq-$RANDOM.example 2>/dev/null | openssl x509 -noout -subject 2>/dev/null || echo "no cert (expected)"
echo "[5] Vercel 验证 TXT 是否已被占:"
dig +short TXT _vercel.$H @1.1.1.1

# 判读:
# - 证书仍有效且续期日期贴近当天 => 域仍绑定在某 Vercel 项目(不可认领)
# - 证书过期/未续 且 HTTP 404 DEPLOYMENT_NOT_FOUND => 悬空嫌疑(已解绑), 但注意:
#   若公网记录被 CF 代理为 A, Vercel 无法自动验证 CNAME; 第三方也加不了 _vercel TXT
#   => 仅当目标方把记录改成 DNS-only/公网可见 CNAME 到 cname.vercel-dns.com 时才可被认领
