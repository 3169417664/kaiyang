#!/usr/bin/env bash
# ─────────────────────────────────────────────────────────────────────────────
# Gofiliate：管理员认证端点接受「低权令牌自建的管理员行」并下发真实会话
#   ── 认证/授权双数据源分离：认证读 admins（低权令牌可写），授权读 admin_roles_lookup（无写入面）
#
# 结论边界（必须照此定性，勿夸大）：
#   [成立] 零凭据 → 低权令牌 → 向 admins 插入 status=ALLOWED、口令自定的管理员行
#          → 该行可反复通过生产管理员认证端点 POST /admin/account/login 取得会话
#   [不成立] role_id 恒为 0（admin_roles_lookup 无该 admin_id，且全站无可写路由）
#            ⇒ 未取得管理员权限，判据 (b)=能登录但无权限，而非 (a)=越权放大
#
# 用法: bash gofiliate_admin_selfcreate_login.sh http://<IP>:8081
# 前置: 零真实凭据；curl 必须 -sk --noproxy '*' 直连（走 mitm/平台代理会改写 JSON 或 TLS EOF = 假阴性）
#       串行 >=3.4s/请求（DB 慢时 >=6.6s），零并发
# ─────────────────────────────────────────────────────────────────────────────
set -u
H="${1:-http://127.0.0.1:8081}"; H="${H%/}"
UA="${ARTEX_UA:-Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36}"
C=(curl -sk --noproxy '*' -A "$UA" -m 30)
J='Content-Type: application/json'
TS=$(date +%s); OUT="./gofiliate_admin_$TS"; mkdir -p "$OUT"
NEWU="p239adm_$RANDOM"
# 口令自定：运行时随机生成（避免把任何真实凭据写进知识库）；同一次运行内第 3/4 步复用它登录
NEWP="${NEWP:-$(openssl rand -base64 12 2>/dev/null || head -c 16 /dev/urandom | base64)}"
echo "  本次随机口令仅存于变量（不打印、不落盘）：$( [ -n "$NEWP" ] && echo set )"

jget() { python3 - "$1" "$2" <<'PY'
import re,sys
b=open(sys.argv[1],encoding='utf-8',errors='replace').read()
m=re.search(sys.argv[2],b); print(m.group(1) if m else '')
PY
}

echo "=== 0) 前置：指纹 + DB 通道健康（排除 Error 1040 期间的 oracle 假阴性） ==="
"${C[@]}" -D "$OUT/root.hdr" -o /dev/null -w 'GET / -> %{http_code} %{size_download}B\n' "$H/"
grep -i '^x-powered-by' "$OUT/root.hdr" || echo '  [!] 未见 X-Powered-By: Gofiliate，可能不是该族或落在前置层'
"${C[@]}" -o "$OUT/sys.json" -w 'GET /affiliate/settings/system-settings -> %{http_code} %{size_download}B\n' \
  "$H/affiliate/settings/system-settings"
head -c 160 "$OUT/sys.json"; echo
echo '  判据：200 + 约 4.1KB JSON ⇒ DB 通道健康；500/含 1040 ⇒ 先停，等 DB 恢复再测'

echo
echo "=== 1) 零凭据取低权令牌（role_id=0） ==="
PROBE="p${TS}_$RANDOM"
"${C[@]}" -D "$OUT/mint.hdr" -o "$OUT/mint.body" \
  -w "GET /affiliate/account/remote-login/$PROBE -> %{http_code} %{size_download}B\n" \
  "$H/affiliate/account/remote-login/$PROBE"
head -c 420 "$OUT/mint.body"; echo
LOWTOK=$(jget "$OUT/mint.body" '"access_token"\s*:\s*"([^"]+)"')
LOWUID=$(jget "$OUT/mint.body" '"user_id"\s*:\s*([0-9]+)')
echo "  access_token=<REDACTED>  user_id=${LOWUID}  role_id=0"
[ -n "$LOWTOK" ] || { echo '  [x] 未取到 access_token：目标不适用（或落在前置层）'; exit 1; }

echo
echo "=== 2) 阴性基线：不存在的用户名（证明登录 oracle 健康，404 才有判据价值） ==="
"${C[@]}" -X POST -H "$J" -d "{\"username\":\"noexist_zzz_${TS}\",\"password\":\"whatever#2026\"}" \
  -o "$OUT/lg_neq.out" -w 'POST /admin/account/login -> %{http_code} %{size_download}B\n' \
  "$H/admin/account/login"
cat "$OUT/lg_neq.out"; echo
echo '  判据：404 + "Username ... could not be found"；若 200/500 先查宿主是否打错、DB 是否 1040'

echo
echo "=== 3) 用低权令牌向 admins 插入管理员行 ==="
"${C[@]}" -X POST -H "$J" -H "Authorization: $LOWTOK" \
  -d "{\"username\":\"$NEWU\",\"password\":\"$NEWP\"}" \
  -o "$OUT/create.out" -w 'POST /admin/settings/permissions/affiliate-managers -> %{http_code} %{size_download}B\n' \
  "$H/admin/settings/permissions/affiliate-managers"
head -c 300 "$OUT/create.out"; echo
echo '  注意：响应固定 500（该端点第二条 role 映射语句恒定 1064 语法错，与 body 字段名无关），但 admins 行已落库'
echo '        password 列存 sha256(salt+明文)、status=ALLOWED；判据只能靠下一步登录回验'

echo
echo "=== 4) 主判据：自建的管理员行通过生产认证端点登录 ==="
"${C[@]}" -X POST -H "$J" -d "{\"username\":\"$NEWU\",\"password\":\"$NEWP\"}" \
  -D "$OUT/lg_self.hdr" -o "$OUT/lg_self.body" \
  -w 'POST /admin/account/login -> %{http_code} %{size_download}B\n' "$H/admin/account/login"
cat "$OUT/lg_self.body"; echo
ADMTOK=$(jget "$OUT/lg_self.body" '"access_token"\s*:\s*"([^"]+)"')
ADMUID=$(jget "$OUT/lg_self.body" '"user_id"\s*:\s*([0-9]+)')
ROL=$(jget "$OUT/lg_self.body" '"role_id"\s*:\s*([0-9]+)')
echo "  期望 200 / 约 197B：payload.user_id=$ADMUID、role_id=$ROL、unsecure_token=admin-deprecated"
echo '  再投一次同样的 body 应再次 200（token 换新）⇒ 该行是真实可登录账号，不是死数据'

echo
echo "=== 5) 会话真实性：无令牌 vs 带令牌 ==="
for p in /admin/account/manager-list /admin/settings/permissions \
         /admin/settings/permissions/1 /admin/settings/permissions/affiliate-managers; do
  "${C[@]}" -o /dev/null -w "  无令牌 $p -> %{http_code} %{size_download}B\n" "$H$p"
  "${C[@]}" -H "Authorization: $ADMTOK" -o "$OUT/$(echo "$p" | tr '/' '_').with" \
    -w "  带令牌 $p -> %{http_code} %{size_download}B\n" "$H$p"
done
echo '  判据：无令牌全 401/65B；带令牌 200（manager-list 约 2.0KB、permissions 约 320B、'
echo '        permissions/1 约 59KB、affiliate-managers 约 2.4KB 并回吐真实管理员名册 username/email/full_name/role_id）'

echo
echo "=== 6) 权限上限判定：与低权令牌逐字节等同 ⇒ 未取得管理员权限 ==="
"${C[@]}" -H "Authorization: $ADMTOK" -o "$OUT/rl1_adm.out" \
  -w '  ADMINTOK remote-login/1 -> %{http_code} %{size_download}B\n' "$H/admin/account/remote-login/1"
"${C[@]}" -H "Authorization: $LOWTOK" -o "$OUT/rl1_low.out" \
  -w '  LOWTOK   remote-login/1 -> %{http_code} %{size_download}B\n' "$H/admin/account/remote-login/1"
cmp -s "$OUT/rl1_adm.out" "$OUT/rl1_low.out" \
  && echo '  IDENTICAL（逐字节相同）⇒ 未由 401 变 200，未冒用真实管理员 user_id' \
  || echo '  [!!] 两者不同，需逐字节复核后再定性'
"${C[@]}" -H "Authorization: $ADMTOK" -o /dev/null \
  -w "  ADMINTOK remote-login/$ADMUID（连自己也不能签） -> %{http_code} %{size_download}B\n" \
  "$H/admin/account/remote-login/$ADMUID"

echo
echo "=== 7) 禁止事项 / 复原注意 ==="
echo '  · 不要对 /admin/settings/permissions/{role_id} 发 PUT（尤其空 body）：实测把该 role 的权限位清零（270→0），副作用真实'
echo '  · 不要试图给新建行补 role：role_id / access_role_id 字段一律 500 + 1064，该端点的映射语句结构性损坏'
echo
echo "产物目录: $OUT"
echo "判据速查: 200|197 建号登录成功 | 404|125 用户名不存在（oracle 健康）| 200|224 低权令牌可用 | 401|65 未认证 | 401|76 无管理员权限"

# ── 根因与判读（供复核，不要只凭 200 就升级定级） ─────────────────────────────
# ① 认证层读 admins 表：POST /admin/account/login 仅校验 username + sha256(salt+password)，
#    行是我们自己插的、口令是我们自己定的 ⇒ 必然 200，与 status/角色无关。
# ② 授权层读 admin_roles_lookup（列：admin_id, access_role_id）：实测 16 行、无新建行；
#    全站 77 条 API 注册表里不存在任何可写该表的路由 ⇒ role_id 恒 0。
# ③ 因此正确定性是「管理员认证面可被间接建号登录」，不是「管理员权限接管」：
#    判据 (a)=越权放大 不成立（/admin/account/remote-login/1 仍 401 且与低权令牌逐字节相同），
#    判据 (b)=能登录但权限为空 成立。