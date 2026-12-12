#!/usr/bin/env bash
# Kong key-auth 在 /auth/v1 前缀内的「前置路径覆盖缺口」判定 + 303 泄露内部前端 vhost
# 用法: bash kong_auth_v1_prefront_probe.sh https://<api-host>
# 铁律: 必须直连（--noproxy '*'；必要时 --resolve <host>:443:<origin-ip> 钉源站）
#       走本机/平台 mitm 代理会得 502 / 000 / 截断 → 全阴性假结论
set -u
H="${1:?usage: $0 https://<api-host>}"
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'
c(){ curl -sk --noproxy '*' --max-time 15 -A "$UA" "$@"; }

echo '### [0] 阴性对照组：证明 key-auth 确实挂在本网关（全部应 401 + No API key found in request）'
for p in /auth/v1/settings /auth/v1/health /auth/v1/user /auth/v1/admin/users '/rest/v1/?select=1'; do
  printf '%-30s ' "$p"
  c -o /tmp/c.b -D - "$H$p" | tr -d '\r' | awk '/^HTTP/{s=$2} /^[Ww][Ww][Ww]-[Aa]uthenticate:/{a=$2} END{print s, a}'
  head -c 90 /tmp/c.b; echo
done
# 期望：401 Key + {"message":"No API key found in request"} + X-Kong-Request-Id

echo '### [1] 主判据 A：/auth/v1/verify 绕过 key-auth，303 Location 直接点名内部前端主机'
c -D /tmp/v.h -o /tmp/v.b \
  "$H/auth/v1/verify?token=deadbeefdeadbeefdeadbeefdeadbeefdeadbeef&type=signup"
tr -d '\r' < /tmp/v.h | grep -Ei '^(HTTP/|location:|x-kong|server:)'
head -c 220 /tmp/v.b; echo
# 期望：303 + Location: https://<内部前端vhost>#error=access_denied&error_code=otp_expired
#       &error_description=Email+link+is+invalid+or+has+expired

echo '### [2] 主判据 B：/auth/v1/callback 同样绕过，回显同一内部主机（排除偶发拼写）'
c -D /tmp/cb.h -o /dev/null "$H/auth/v1/callback"
tr -d '\r' < /tmp/cb.h | grep -Ei '^(HTTP/|location:)'
# 期望：303 + Location: https://<同一内部前端vhost>?error=invalid_request&error_code=bad_oauth_callback

echo '### [3] 其余前置端点（同样不需要 apikey），三档互不相同才说明真进了 GoTrue'
printf 'jwks      '; c -o /tmp/j.b -w '%{http_code} %{size_download}B ' "$H/auth/v1/.well-known/jwks.json"; cat /tmp/j.b; echo
printf 'saml      '; c -o /tmp/s.b -w '%{http_code} %{size_download}B ' "$H/auth/v1/sso/saml/metadata"; head -c 130 /tmp/s.b; echo
printf 'authorize '; c -o /tmp/a.b -w '%{http_code} %{size_download}B ' "$H/auth/v1/authorize?provider=github"; head -c 170 /tmp/a.b; echo
#   200 {"keys":[]}                       → GoTrue 启用，当前无对外签发密钥
#   404 saml_provider_disabled            → 端点存在、SAML 关闭
#   400 validation_failed/Unsupported provider（或 Provider <x> could not be found）

echo '### [4] 泄露主机核验：换 Host 直打 443，确认是独立 vhost 而非网关兜底'
VH=$(grep -i '^location:' /tmp/v.h | head -1 | sed -E 's#.*https://([^/#?]+).*#\1#' | tr -d '\r')
if [ -n "${VH:-}" ]; then
  echo "[*] leaked host = $VH"
  c -D - -o /tmp/vh.html "https://$VH/" | tr -d '\r' | grep -Ei '^(HTTP/|server:|content-type:)'
  for p in /cabinet /api/content /studio /rest/v1/ /auth/v1/settings /storage/v1/version; do
    printf '%-34s ' "$VH$p"; c -o /dev/null -w '%{http_code} %{size_download}B\n' "https://$VH$p"
  done
fi
# 期望：/ → 200 前端落地页（lang 与站点业务语言一致）；/cabinet → 303 /login；
#       /api/content → 401 业务鉴权 JSON；管理面路径 → nginx 404 小体积 HTML
#       ⇒ 与 api 网关职责分离，是真实存在的独立前端站点，不是网关兜底页

# ── 判据汇总（三态必须同时成立，缺一不可）────────────────────────────
# A. 阴性对照 /auth/v1/settings、/auth/v1/health、/auth/v1/user、/auth/v1/admin/users、
#    /rest/v1/ 全部 401 + WWW-Authenticate: Key + X-Kong-Request-Id
#    ⇒ key-auth 只对「常规路径」生效，不是整站无鉴权
# B. /auth/v1/verify 与 /auth/v1/callback 无 apikey 得 303，Location 指向同一内部主机
#    ⇒ 前置路径（GoTrue 自身要用的回跳地址）被 Kong 白名单/漏配放过
# C. /auth/v1/.well-known/jwks.json 200、/auth/v1/sso/saml/metadata 404 saml_provider_disabled、
#    /auth/v1/authorize 400 validation_failed
#    ⇒ 请求真进了 GoTrue 业务层（不是边缘兜底 200 页）
#
# ── 判定为「覆盖缺口」而不是「整站无鉴权」的硬条件 ──────────────────
# 若 /auth/v1/settings 也是 200，结论要改写为整站无鉴权；本类场景必须保留 A 组阴性对照。
#
# ── 已排除的放大路径（别过度声称）────────────────────────────────
# 1) redirect_to / 明文与 URL 编码两种写法在 verify 与 callback 上均被忽略，303 恒回固定主机
#    ⇒ 不存在开放重定向。
# 2) verify 的 type=signup|invite|recovery|email_change|magiclink 五取值对无效 token 回显完全一致
#    ⇒ 未见可用于邮箱枚举的分叉。
# 3) 同一网关下 /storage/v1 整段前缀漏挂属另一处缺口，单独记录（见本库
#    kong-key-auth-prefix-miss-supabase-storage-v1），本条只针对 /auth/v1 前缀内部的
#    前置路径与主机泄露。
#
# ── 影响边界（定级 low 的理由）──────────────────────────────────
# 成立：确认该环境启用 GoTrue；匿名枚举其前置端点；零凭据获知内部前端主机名，
#       而该主机托管登录入口与业务接口（/cabinet → /login、/api/content 401），
#       为后续钓鱼/横向与登录逻辑测试提供精确入口。
# 不成立：端点不返回用户数据、不返回 token、不签发会话 ⇒ 不构成账户接管。
#
# ── 常见假阴性 ────────────────────────────────────────────────
# a) 走 mitm/平台代理：502 / 000 / TLS EOF ⇒ 必须 --noproxy '*'，必要时 --resolve 钉源站 IP。
# b) 只测 /auth/v1/settings 见 401 就下「全站有鉴权」结论 —— 必须逐个打前置路径。
# c) token 用太短的串被 GoTrue 400 掉，误以为路径不存在；用 40 位 hex（sha1 长度）。
# d) 泄露主机只验证 DNS 存在就收工 —— 必须真正 GET 一次，确认 200 业务页 + 独立 vhost 行为。