#!/usr/bin/env bash
# basekx 主站 80 端口 HTTP→HTTPS 跳转缺失 + /uc/p/* 认证端点在明文口被应用层完整受理
# 只读/零真实凭据（哨兵邮箱 + 哨兵口令，不完成登录）；串行间隔 >= 1.1s；务必 --noproxy '*'
set -u
T="${1:-www.basekx.com}"
UA="${ARTEX_UA:-Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0 Safari/537.36}"
PROBE_MAIL="${PROBE_MAIL:-zzq9nx8795probe@example.com}"   # 一次性哨兵邮箱，勿用真实账号
OUT="${OUT:-./bkx80}"
mkdir -p "$OUT"; cd "$OUT" || exit 1
h(){ echo; echo "=== $* ==="; }

h "[1] 明文口是否直接给应用（判据：200 + text/html 且无 Location / 无 301/308）"
curl -sS --noproxy '*' -A "$UA" -D h80_root.txt -o b80_root.bin "http://$T/"
grep -iE '^(HTTP/|Location:|Strict-Transport-Security:)' h80_root.txt
echo -n "size="; wc -c < b80_root.bin; sha256sum b80_root.bin
sleep 1.1

h "[2] 443 同路径比对（size/sha 相同 ⇒ 明文口与 443 同构承载完整 SPA）"
curl -sS --noproxy '*' -A "$UA" -D h443_root.txt -o b443_root.bin "https://$T/"
grep -iE '^(HTTP/|Strict-Transport-Security:)' h443_root.txt
echo -n "size="; wc -c < b443_root.bin; sha256sum b443_root.bin
if cmp -s b80_root.bin b443_root.bin; then
  echo "[+] 80/443 body 逐字节相同（本例 7273B, sha256=0f5e8528...f66535）"
else
  echo "[-] 不一致：可能命中了不同边缘节点或不同构建，重试/钉 IP 后再判"
fi
sleep 1.1

h "[3] HSTS 是否带 preload（无 preload + 80 不跳转 ⇒ 首访/隐私窗口/脚本客户端仍走明文）"
grep -i '^strict-transport-security' h443_root.txt || echo "[-] 443 无 HSTS"
echo "说明：浏览器不采纳明文响应里的 HSTS 头，因此 80 口即使回同样的头也无效"

h "[4] 匿名认证端点是否在明文口被应用层完整受理（80 vs 443 逐字节同 sha）"
# 4a 发码端点
curl -sS --noproxy '*' -A "$UA" -D h80_vc.txt -o b80_vc.bin -X POST "http://$T/uc/p/verify/code" \
  -H 'Content-Type: application/x-www-form-urlencoded' \
  --data "username=${PROBE_MAIL}&judgeToken=&smsType=SMS"
cat b80_vc.bin; echo; sha256sum b80_vc.bin
sleep 1.1
curl -sS --noproxy '*' -A "$UA" -D h443_vc.txt -o b443_vc.bin -X POST "https://$T/uc/p/verify/code" \
  -H 'Content-Type: application/x-www-form-urlencoded' \
  --data "username=${PROBE_MAIL}&judgeToken=&smsType=SMS"
sha256sum b443_vc.bin
cmp -s b80_vc.bin b443_vc.bin && echo "[+] 发码端点 80/443 同 sha ⇒ 明文口完整受理" \
                              || echo "[-] 不一致，人工确认"
sleep 1.1

# 4b 口令字段：从 bundle 取 RSA 公钥（SPKI），用哨兵口令加密后提交
#    判据：RSA 密文 → 120B "Verification timeout"；不加密/缺 password → 67B "System busy"
h "[4b] 取 bundle 与 RSA 公钥（bundle 路径从首页 HTML 里 grep）"
BUNDLE=$(grep -oE '/static/js/main\.[a-f0-9]+\.chunk\.js' b80_root.bin | head -1)
echo "bundle=${BUNDLE:-<未匹配，手工从 HTML 取 .js>}"
[ -n "${BUNDLE:-}" ] && curl -sS --noproxy '*' -A "$UA" "http://$T${BUNDLE}" -o main.js
grep -oE 'MII[A-Za-z0-9+/=]{100,}' main.js 2>/dev/null | sort -u | head -3
# 前端 API 源与 Cookie 策略（旁证：页面协议决定 API 协议）
echo "--- API 源 / setSharedCookie ---"
grep -oE 'const\{protocol:[a-zA-Z]+\}=window\.location' main.js 2>/dev/null
grep -oE 'setSharedCookie[^;]{0,160}' main.js 2>/dev/null | head -2

# 用公钥加密哨兵口令（pip install pycryptodome），输出 pw.txt 后再 POST
cat > rsa_pw.py <<'PY'
import sys, base64
from Crypto.PublicKey import RSA
from Crypto.Cipher import PKCS1_v1_5
pem = sys.stdin.read().strip()
key = RSA.import_key("-----BEGIN PUBLIC KEY-----\n" + pem + "\n-----END PUBLIC KEY-----\n")
ct = PKCS1_v1_5.new(key).encrypt(b"SentinelInvalid8795")
print(base64.b64encode(ct).decode())
PY
# grep -oE 'MII[A-Za-z0-9+/=]{100,}' main.js | sort -u | head -1 | python3 rsa_pw.py > pw.txt
# PW=$(tr -d '\n' < pw.txt)
# curl -sS --noproxy '*' -A "$UA" -D h80_login.txt -o b80_login.bin -X POST "http://$T/uc/p/login/first" \
#   -H 'Content-Type: application/x-www-form-urlencoded' \
#   --data "username=${PROBE_MAIL}&password=${PW}&judgeToken=&telCountryCode=86"
# curl -sS --noproxy '*' -A "$UA" -D h443_login.txt -o b443_login.bin -X POST "https://$T/uc/p/login/first" \
#   -H 'Content-Type: application/x-www-form-urlencoded' \
#   --data "username=${PROBE_MAIL}&password=${PW}&judgeToken=&telCountryCode=86"
# cat b80_login.bin; sha256sum b80_login.bin b443_login.bin; cmp -s b80_login.bin b443_login.bin && echo "[+] 口令字段在明文口被解析"

h "[5] 80 口是否下发 Set-Cookie（判据：无 ⇒ 会话固定不成立，只主张口令截获）"
grep -i '^set-cookie' h80_root.txt h80_vc.txt 2>/dev/null || echo "[+] 80 口无 Set-Cookie"
echo "提示：setSharedCookie 为 'path=/; domain=<mainDomain>; secure; SameSite=None' ⇒ 会话 Cookie 不会随明文请求发送"

h "[6] 判据汇总"
echo "1) 80 是 200 且无 Location/301/308            → 跳转缺失"
echo "2) 80/443 body 逐字节相同                     → 明文口承载完整应用"
echo "3) 匿名认证端点在 80 口返回与 443 相同 → 认证面明文可达"
echo "4) RSA 口令 → 120B Verification timeout；不加密 → 67B System busy → 口令字段被服务端解析"
echo "5) 前端 API 源 = \${window.location.protocol}//\${document.domain} → http 页面下口令明文上送"
echo
echo "证伪：出现 301/308、认证端点在 80 被拒/仅回升级、bundle 硬编码 https/强制升级 —— 任一即不成立。"
echo "产物：h*.txt b*.bin main.js（交付时保留原始响应头/体）"

# ============ 2026-11-18 task#15 / finding_id=376 实测锚点 ============
# ① GET http://www.basekx.com/            -> 200, 7273B, sha256 0f5e8528…f66535, 无 Location
#    Strict-Transport-Security: max-age=31536000; includeSubDomains（无 preload）
# ② GET https://www.basekx.com/           -> 200, 7273B, 同 sha
# ③ POST http://www.basekx.com/uc/p/verify/code -> 200/38B {"code":0,"msg":"success","data":true}
#    与 https 同请求逐字节同 sha（0a7d2957…）
# ④ POST http://www.basekx.com/uc/p/login/first（RSA 哨兵口令）
#    -> 200/120B {"code":-1,"msg":"Verification timeout, ..."}，与 https 同 sha（2e8a653c…）
#    不加密口令时两端同为 67B "System busy" ⇒ 服务端确已解密口令字段，仅被 GeeTest 挡下
# ⑤ 80 口 /、/pro/p/app/conf、/uc/p/gt/init、/uc/p/country/list、/uc/p/login/first、
#    /uc/p/verify/code 均无 Set-Cookie；bundle setSharedCookie 带 secure; SameSite=None
# 产物：/opt/artex/data/tasks/15/i8795/（hsts_443.txt h80.txt b_http_login2.txt
#       b_https_login2.txt rsa_pw.txt）