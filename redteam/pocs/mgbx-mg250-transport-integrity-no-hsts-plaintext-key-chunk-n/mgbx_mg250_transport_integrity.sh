#!/usr/bin/env bash
# MGBX 系白标站群：传输保护链完整性判定
#   HSTS 全通道 + 80 明文直出 + 口令公钥随明文 JS 下发(无 SRI) + cookie 属性
# 用法: ./transport_integrity.sh www.mgbx.com www.mg250.net 18.138.71.141 47.130.241.23 52.220.165.213 23.147.76.2 23.145.196.3
# 只读 GET，零凭据；串行间隔 >=1s；必须 --noproxy '*' 直连
set -u
MAIN=$1; WL=$2; shift 2; IPS=("$@")
UA="${ARTEX_UA:-Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36}"

echo "=== [1] HSTS 全通道扫描（判据：全部不含 strict-transport-security）==="
for URL in "https://$MAIN/" "https://$WL/" "https://$MAIN/__hsts_probe_404_$$"; do
  echo "--- $URL"
  curl -sS --noproxy '*' -k -m 15 -A "$UA" -o /dev/null -D - "$URL" \
    | grep -iE '^(HTTP/|strict-transport-security:|content-length:|server:|x-cache:)' || true
  sleep 1
done
for IP in "${IPS[@]}"; do
  echo "--- https://$MAIN/ [--resolve 443:$IP]"
  curl -sS --noproxy '*' -k -m 15 -A "$UA" --resolve "$MAIN:443:$IP" -o /dev/null -D - "https://$MAIN/" \
    | grep -iE '^(HTTP/|strict-transport-security:|content-length:|server:)' || true
  sleep 1
done

echo "=== [2] 80 明文口（判据：200 + text/html 且无 Location）==="
for H in "$MAIN" "$WL"; do
  echo "--- http://$H/"
  curl -sS --noproxy '*' -m 15 -A "$UA" -o "/tmp/b_$H.http" -D "/tmp/h_$H.http" "http://$H/" || true
  grep -iE '^(HTTP/|Location:|content-length:|server:)' "/tmp/h_$H.http" || true
  wc -c < "/tmp/b_$H.http" 2>/dev/null || true
  sleep 1
done
# 白标 200/347374B = 明文承载完整前端；主品牌 301 只是明文响应，可被 on-path 丢弃

echo "=== [3] 口令加密脚本：明文下发 + 完整性（无 SRI）==="
CHUNK="/_next/static/chunks/pages/_app-<BUILD_HASH>.js"   # 从首页 <script src> 取
curl -sS --noproxy '*' -m 30 -A "$UA" -o /tmp/app_http.js  "http://$WL$CHUNK"  || true
curl -sS --noproxy '*' -m 30 -A "$UA" -o /tmp/app_https.js "https://$WL$CHUNK" || true
md5sum /tmp/app_http.js /tmp/app_https.js 2>/dev/null || true
cmp -s /tmp/app_http.js /tmp/app_https.js \
  && echo "[+] 明文副本与 https 副本逐字节相同 -> 公钥随明文通道下发，无签名保护" \
  || echo "[-] 不一致：不同构建或命中不同边缘，钉 IP 复测"
echo "--- 内嵌公钥（只取 sha256，不抄全文）"
grep -oE 'setPublicKey\("[A-Za-z0-9+/=]+' /tmp/app_http.js | sed 's/setPublicKey("//' | \
  while read -r k; do printf '%s' "$k" | sha256sum | sed "s#-#$k（前缀 $(printf '%s' "$k" | cut -c1-24)…）#"; done
echo "--- 首页 integrity 出现次数（期望 0）"
curl -sS --noproxy '*' -m 15 -A "$UA" "http://$WL/" | grep -c 'integrity=' || true
echo "--- 登录 chunk 静态核对：口令提交点与 sign 头"
# 例: (0,y.HI)(ef.getFieldValue("password"),!1)  ;  sign: m.Nb(Date.now())/m.ZG(Date.now())
curl -sS --noproxy '*' -m 30 -A "$UA" -o /tmp/chunk_3411.js "http://$WL/_next/static/chunks/pages/3411-<HASH>.js" || true
grep -oE 'getFieldValue\(\"password\"\)|m\.(Nb|ZG)\(Date\.now\(\)\)' /tmp/chunk_3411.js | sort -u || true

echo "=== [4] 是否存在运行时可取公钥的端点（有则可作为替代信任根 -> 结论降级）==="
for P in "/uaapi/uaa/authorize/passwd/publicKey" "/uaapi/authorize/passwd/publicKey"; do
  for BASE in "https://$MAIN" "https://$WL" "http://$WL"; do
    printf -- "--- %s%s -> " "$BASE" "$P"
    curl -sS --noproxy '*' -k -m 15 -A "$UA" -o /tmp/pk.bin -w '%{http_code} %{size_download}B\n' "$BASE$P" || true
    sleep 1
  done
done
# 三通道一致 403/915B（嵌套 CDN 失败页）且前端常量无调用点 -> 无第二来源

echo "=== [5] 会话写入属性（静态 + 动态）==="
# 动态：服务端是否下发会话 cookie
curl -sS --noproxy '*' -m 15 -A "$UA" -H 'version: 1.6.5' -H 'platform: web' -H 'tenantId: 4' \
  -D - -o /dev/null "http://$WL/uc/p/gt/init" | grep -iE '^(HTTP/|Set-Cookie:)' || true
# 静态：Passkey 成功分支写 token 的选项（cookie-es 默认仅 path/expires/domain）
# 对照另一分支 setSharedCookie: "token=…; path=/; domain=<主域>; secure; SameSite=None"
grep -oE '\.Z\.set\(\"token\"[^)]*\)' /tmp/app_http.js | head

# ================= 2026-11-18 实测记录（task#17 / finding_id=326）=================
# ① https://www.mgbx.com/                 -> HTTP/2 200, content-length 347374, 无 HSTS
# ② --resolve :443:18.138.71.141 / 47.130.241.23 / 52.220.165.213 -> 200/347374, 无 HSTS
# ③ --resolve :443:23.147.76.2 / 23.145.196.3（共享边缘）        -> 200/347374, x-cache: validate control, 无 HSTS
# ④ https://www.mg250.net/               -> 200, 无 HSTS；https 随机 404 亦无
# ⑤ http://www.mgbx.com/                 -> 301 Location: https://www.mgbx.com/ (167B, 无 HSTS)
# ⑥ http://www.mg250.net/                -> 200, 347374B 完整前端（无 Location）
# ⑦ http://18.138.71.141/（ALB:80）      -> 200, 347374B 明文
# ⑧ http://www.mg250.net/_next/static/chunks/pages/_app-f2086d233fb3ad3e.js
#      -> 200, 960509B, md5 2c626f31ae780bb7594a120c4fd10ea2，与 https 副本逐字节相同
#      内含 setPublicKey("MIGfMA0GCSqGSIb3…")，模块 15546 = JSEncrypt
#      口令公钥 sha256 e24db905…，sign 公钥 sha256 81cb9267…（均 1024-bit RSA）
# ⑨ 首页 script 全相对路径，integrity= 出现 0 次
# ⑩ /uaapi/uaa/authorize/passwd/publicKey 与 /uaapi/authorize/passwd/publicKey
#      在 edge443 / ALB443 / ALB80 均 403 / 915B（三通道逐字节一致）
#      SIGNUP_PASSWD_PUBLICKEY:s("/uaa/authorize/passwd/publicKey") 全构建 1 次、无调用点
# ⑪ ALB80 GET /uc/p/gt/init -> 200 {"code":0,…,"gt":"82191d0e…"}，无 Set-Cookie
#    GET /uc/p/login/first -> 405 Allow: POST，无 Set-Cookie
# ⑫ 前端 Passkey 成功分支 P.Z.set("token", i.token)（cookie-es 默认，无 secure/sameSite）
#    另一分支 setSharedCookie 显式 secure; SameSite=None -> 属性不一致
# 产物: /opt/artex/data/tasks/17/i7298/
#
# 【结论】口令"加密"的信任根（RSA 公钥）只存在于一份可被 on-path 逐字节替换的明文 JS 里；
# 且全通道无 HSTS，浏览器不会强制升级、主品牌 301 也可被中间人丢弃。
# 【证伪条件】任一通道返回 HSTS / 明文页面不可达 / 脚本被 SRI 固定 / 存在与内嵌公钥一致的运行时公钥端点。