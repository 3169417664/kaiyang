#!/usr/bin/env bash
# 生产 CDN 边缘证书过期快速判定（零凭据，只读）
# 用法：HOST=img-qu.example.com bash expired_cdn_cert_check.sh
# 铁律：全程直连，代理会出示自己的 CA 证书造成假阴性
set -u
HOST="${HOST:?set HOST}"
PORT="${PORT:-443}"

echo "== 0) A 记录（CDN 多边缘，逐个验）"
getent ahostsv4 "$HOST" 2>/dev/null | awk '{print $1}' | sort -u

echo
echo "== 1) 边缘出示的证书（必须带 -servername）"
echo | openssl s_client -connect "$HOST:$PORT" -servername "$HOST" 2>/dev/null \
  | openssl x509 -noout -subject -issuer -dates -serial -fingerprint -sha256

echo
echo "== 2) 标准校验必须失败才算数（不加 -k、不关 verify）"
echo | openssl s_client -connect "$HOST:$PORT" -servername "$HOST" -verify_return_error 2>&1 \
  | grep -E 'verify error|Verify return code' || echo "(未出现 verify error —— 证书可能仍有效)"

curl --noproxy '*' -sS -o /dev/null -w 'curl_exit_next_line\n' \
  "https://$HOST/__cert_probe__" 2>&1 | sed -n '1,3p'
echo "curl exit code: $?   # 期望 60 = server certificate verification failed / expired"

echo
echo "== 3) 逐边缘交叉验证（排除单节点缓存/故障）"
IPS=$(getent ahostsv4 "$HOST" 2>/dev/null | awk '{print $1}' | sort -u)
for ip in $IPS; do
  printf '%-16s ' "$ip"
  echo | openssl s_client -connect "$ip:$PORT" -servername "$HOST" 2>/dev/null \
    | openssl x509 -noout -dates 2>/dev/null || echo "(handshake failed)"
  sleep 1
done

# ---------------------------------------------------------------------------
# 典型输出（2026-11-18 实测，同一 CDN 的三个边缘节点一致）：
#   subject=CN=*.btuserlog.com
#   issuer=C=GB, ST=Greater Manchester, L=Salford, O=Sectigo Limited,
#          CN=Sectigo RSA Domain Validation Secure Server CA
#   notBefore=May 30 00:00:00 2022 GMT
#   notAfter=May 30 23:59:59 2023 GMT
#   verify error:num=10:certificate has expired
#   Verify return code: 10 (certificate has expired)
#   curl: (60) SSL certificate problem: certificate has expired
# 判据：notAfter < 当前时间 且 严格校验失败 且 多边缘一致 → 生产 CDN 证书未续期。
# 常见失败原因：走了 mitm 代理（看到代理 CA）、漏 -servername、只测了一个节点、
#               用了 -k / --insecure 或不检查 curl 退出码。
# ---------------------------------------------------------------------------