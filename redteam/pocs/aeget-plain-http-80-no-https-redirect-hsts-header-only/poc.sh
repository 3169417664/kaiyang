#!/usr/bin/env bash
# aeget.com 80 端口 HTTP→HTTPS 强制跳转缺失（HSTS 仅响应头）判定
# 只读 GET/HEAD，串行间隔 >=2.5s；无需凭据。
set -u
T="${1:-www.aeget.com}"
UA="${ARTEX_UA:-Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0 Safari/537.36}"

echo "=== [1] 明文口是否直接返回应用（判据：200 + text/html 且无 Location/3xx）==="
curl -sS --noproxy '*' -A "$UA" -D - -o b_root.bin "http://$T/" | tee h_root.txt | head -20
echo "--- body size / sha256 ---"
wc -c < b_root.bin; sha256sum b_root.bin
grep -iE '^(HTTP/|Location:|Strict-Transport-Security:)' h_root.txt
echo "=== 若出现 301/308 或 Location: https:// → 已强制跳转，本条不成立 ==="
sleep 2.5

echo
echo "=== [2] 登录页在明文口是否同样 200 无跳转 ==="
curl -sS --noproxy '*' -A "$UA" -D - -o b_login.bin "http://$T/login?from=app&version=1.6.8" | tee h_login.txt | head -20
wc -c < b_login.bin; sha256sum b_login.bin
sleep 2.5

echo
echo "=== [3] 受保护前缀在明文口是否被同一层拦截（期望 403/0B，与 443 同形）==="
curl -sS --noproxy '*' -A "$UA" -o /dev/null -w 'code=%{http_code} size=%{size_download}\n' \
  "http://$T/uc/u/user/infos"
sleep 2.5

echo
echo "=== [4] 匿名业务 API 明文可达 + 与 443 逐字节比对（判据：200 JSON，size/sha 与 https 一致）==="
curl -sS --noproxy '*' -A "$UA" -D h_api_80.txt -o b_api_80.bin "http://$T/pro/p/config/coins"
head -3 h_api_80.txt; wc -c < b_api_80.bin; sha256sum b_api_80.bin
sleep 2.5
curl -sS -A "$UA" -D h_api_443.txt -o b_api_443.bin "https://$T/pro/p/config/coins"
head -1 h_api_443.txt; wc -c < b_api_443.bin; sha256sum b_api_443.bin
echo "--- 判定 ---"
if cmp -s b_api_80.bin b_api_443.bin; then
  echo "[+] 80 与 443 返回逐字节相同 → 明文口承载完整 API 面，判定成立"
else
  echo "[-] 两者不同，需人工确认（可能命中 CDN 不同边缘或不同构建）"
fi

echo
echo "=== [5] 旁证：HTTPS 侧是否下发 HSTS（有 HSTS 但 80 不跳转 = 仅响应头，首访仍明文）==="
grep -i 'strict-transport-security' h_login.txt || curl -sS -A "$UA" -D - -o /dev/null "https://$T/" | grep -i strict-transport-security

echo
echo "产物：h_root.txt h_login.txt b_*.bin h_api_80.txt h_api_443.txt"

# ============ 2026-11-17 task#19 / finding_id=3 复验实测记录 ============
# ① GET http://www.aeget.com/  -> 200 text/html，无 Location/3xx，
#    Strict-Transport-Security: max-age=31536000; includeSubDomains
#    body 7717B sha256=679fde3b5c54237eecd7c7afd3eb8ffed732c34eac1edb38f6ab4c54df16c7aa
# ② GET http://www.aeget.com/login?from=app&version=1.6.8 -> 200 7717B 同 sha（同一 SPA 壳）
# ③ GET http://www.aeget.com/pro/p/config/coins -> 200 application/json 7255B
#    sha256=d6280946...3743；与 https 同路径 7255B 同 sha，cmp 逐字节相同
# ④ GET http://www.aeget.com/uc/u/user/infos -> 403 / 0B（与 https 同路径一致）
# ⑤ SPA 壳内无 meta refresh / location.replace 强制 https；资源相对路径
#    → 页面协议决定 API 协议，手输 http:// 的用户全程停留明文
# 原始响应头/体：/opt/artex/data/tasks/19/i152/
#   h_root/ h_login/ h_api80/ h_api443/ h_uc80/ h_uc443/ b_*.bin