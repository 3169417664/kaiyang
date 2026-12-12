curl -sS -o /dev/null -w '%{http_code} %{size_download} TTFB=%{time_starttransfer}\n' 'https://TARGET/media/<hash>/<wide-image>?height=4999&x=$(date +%s%N)'
# 期望：200，Content-Length 远大于源图，TTFB 数秒~十几秒
# 并发验证（受控）：
for i in $(seq 1 12); do curl -sS -m 150 -o /dev/null -w "b$i %{http_code} %{time_starttransfer}\n" "https://TARGET/media/<hash>/<wide-image>?height=4999&x=$(date +%s%N)$i" & done; wait