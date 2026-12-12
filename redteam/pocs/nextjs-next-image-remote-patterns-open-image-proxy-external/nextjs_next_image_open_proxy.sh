#!/usr/bin/env bash
# Next.js /_next/image remotePatterns 过宽（任意外部 HTTPS 图片代理）探活
# 用法: bash nextjs_next_image_open_proxy.sh https://target.example
# 注意: 有本机/环境代理时必须 --noproxy '*'，否则假阴性。

set -u
H="${1:?usage: $0 https://target.example}"
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0 Safari/537.36'
CURL=(curl -sk --noproxy '*' -A "$UA")

echo "== [1] 阳性对照：本地相对路径（应 200 image/*，证明优化器在跑）"
"${CURL[@]}" -o /dev/null -D - "$H/_next/image?url=%2Ffavicon.ico&w=64&q=75" | head -20

echo
echo "== [2] 阴性对照：不存在的内部路径（应 400 INVALID_IMAGE_OPTIMIZE_REQUEST）"
"${CURL[@]}" -o /dev/null -D - "$H/_next/image?url=%2Fnope-9f3a2.png&w=64&q=75" | head -20

echo
echo "== [3] 任意外部 HTTPS 图片（应 200 + 重编码，证明服务端出站抓取）"
SRC="https://httpbin.org/image/png?nonce=$(date +%s)"
ENC=$(python3 -c 'import sys,urllib.parse;print(urllib.parse.quote(sys.argv[1],safe=""))' "$SRC")
"${CURL[@]}" -o proxied.png -D proxied.hdr \
  "$H/_next/image?url=${ENC}&w=64&q=75"
echo "--- 回包头"
grep -i -E 'HTTP/|content-type|content-length|x-vercel-cache|x-vercel-error|x-matched-path' proxied.hdr
echo "--- 产物类型/尺寸（被缩放即为重编码成功）"
file proxied.png

# 对照: 源站直取同图，比较 length 与像素尺寸
"${CURL[@]}" -o direct.png -w 'direct: %{http_code} %{size_download} %{content_type}\n' "$SRC"
file direct.png

echo
echo "== [4] 内网面（预期全部失败：400 / 502 PRIVATE_IP）"
for u in \
  'http%3A%2F%2F169.254.169.254%2Flatest%2Fmeta-data%2F' \
  'https%3A%2F%2F%5B%3A%3A1%5D%2Fa.png' \
  'https%3A%2F%2F127.0.0.1.nip.io%2Fa.png' ; do
  code=$("${CURL[@]}" -o /dev/null -w '%{http_code}' "$H/_next/image?url=${u}&w=64&q=75")
  echo "  ${code}  ${u}"
done
