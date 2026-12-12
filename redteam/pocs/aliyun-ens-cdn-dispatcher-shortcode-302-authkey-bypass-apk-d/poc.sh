#!/usr/bin/env bash
# 分发器短码 → 302 现场签发 OSS 签名 URL → 未授权读取整包 APK
# 用法:
#   DIST_HOST=nghjvnw8vmbk.syvhasjv3.dxnqxw.com SHORTCODE=8d7feef8e8599e00 ./dist_shortcode_apk.sh
#   DIST_HOST=... SHORTCODE=05e73ec7bd9a0d45 FETCH=1 ./dist_shortcode_apk.sh   # FETCH=1 时真拉整包
set -u
DIST_HOST="${DIST_HOST:?set DIST_HOST (分发器主机, 如 xxxx.<suffix>.dxnqxw.com)}"
SHORTCODE="${SHORTCODE:?set SHORTCODE (16hex, 如 8d7feef8e8599e00)}"
FETCH="${FETCH:-0}"
UA="${UA:-Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36}"
C="curl -sk --noproxy '*' --max-time 20 -A \"$UA\""

echo "=== [0] 基线：真实对象路径应被 CDN 鉴权挡住（403 no url arg auth_key）"
$C -D - -o /dev/null "https://$DIST_HOST/__kbprobe_nonexist_\$\$" | sed -n '1p;/Tengine/p'

echo "=== [1] 短码 → 期望 302 + Location 带新 auth_key"
HDR="$(mktemp)"
$C -D "$HDR" -o /dev/null "https://$DIST_HOST/$SHORTCODE"
head -1 "$HDR"; grep -i '^location:' "$HDR"
CODE=$(head -1 "$HDR" | awk '{print $2}')
if [ "$CODE" != "302" ]; then
  echo "[-] 非 302：$CODE （402=短码不存在/失效, 403=非 hex 形态或被拦）"
  exit 1
fi
LOC=$(grep -i '^location:' "$HDR" | sed 's/^[Ll]ocation: *//' | tr -d '\r')
rm -f "$HDR"

echo "=== [2] 立刻用新 Location 取头 32 字节验真（旧签名 ~60s 后即 403 expired timestamp）"
$C -r 0-31 -D - -o /tmp/apkhead.bin "$LOC" | sed -n '1p;/Content-Type/p;/Content-Range/p;/x-oss-cdn-auth/p'
echo "--- magic:"; xxd -l 16 /tmp/apkhead.bin
# 期望: 206 / application/vnd.android.package-archive / Content-Range: bytes 0-31/<total> / x-oss-cdn-auth: success / 504b 0304

echo "=== [3] 存在性 oracle：随机 16hex → 402 = 不存在；非 hex → 403"
$C -o /dev/null -w 'random16hex: %{http_code}\n' "https://$DIST_HOST/0123456789abcdef"
$C -o /dev/null -w 'non-hex    : %{http_code}\n' "https://$DIST_HOST/zzzzzzzzzzzzzzzz"

if [ "$FETCH" = "1" ]; then
  echo "=== [4] 拉整包"
  $C -o "$SHORTCODE.apk" "$LOC" && ls -l "$SHORTCODE.apk" && xxd -l 4 "$SHORTCODE.apk"
fi
echo "=== done. 整包失败先看是否超过 60s：回 [1] 重新换 Location，不要复打旧 URL"