#!/usr/bin/env bash
# Caddy 边缘 Host/SNI 面定型脚本（判是否 SNI 白名单、是否单站）
EDGE="${1:-103.249.108.10}"
for sni in "$2" tz3.example.com notexist.invalid; do
  echo "== SNI=$sni =="
  echo | openssl s_client -connect "$EDGE:443" -servername "$sni" 2>&1 | grep -E "CN *=|alert|Verify return"
done
# 已知可用 SNI 下做 Host 差分，判据：正文含 "Default for" 即未挂载
curl -sS -k --noproxy '*' --resolve "${2}:443:${EDGE}" -H 'Host: 127.0.0.1' "https://${2}/" -D - | head -12
