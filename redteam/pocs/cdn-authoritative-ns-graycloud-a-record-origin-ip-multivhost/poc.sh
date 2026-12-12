#!/usr/bin/env bash
# CDN 权威 NS 灰云 A 记录 → 源站 IP → 多品牌 vhost 直连绕过 CDN
set -u
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'
APEX='<apex-domain>'
SIBLINGS=( '<sibling-1>' '<sibling-2>' '<sibling-3>' )   # 镜像/兄弟域候选

# 0) 取权威 NS（不要用公共递归来判灰云）
mapfile -t NS < <(dig +short NS "$APEX" | sed 's/\.$//')
echo "[*] authoritative NS: ${NS[*]:-<none>}"

# 1) 对权威 NS 直查 A，找非 CDN 段的 IP
for d in "${SIBLINGS[@]}"; do
  for ns in "${NS[@]}"; do
    ip=$(dig +short A "$d" @"$ns" | tail -n1)
    [ -n "$ip" ] && echo "[A] $d @$ns -> $ip"
  done
done | sort -u

# 2) 直连该 IP，用 Host 头逐个试品牌
IP='<origin-ip>'
curl -k -sS -D - --noproxy '*' -o /tmp/origin.html \
     "https://$IP/" -H "Host: ${SIBLINGS[0]}" -A "$UA" | head -20
echo "---"
grep -oE '<title>[^<]*</title>' /tmp/origin.html | head -3

# 3) 端口面
timeout 5 bash -c "cat < /dev/null > /dev/tcp/$IP/22" 2>/dev/null && echo "[+] 22 open"
timeout 5 bash -c "exec 3<>/dev/tcp/$IP/22; head -c 120 <&3"