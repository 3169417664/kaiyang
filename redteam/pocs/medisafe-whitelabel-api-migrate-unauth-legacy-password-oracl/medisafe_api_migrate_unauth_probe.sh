#!/usr/bin/env bash
# Medisafe 白标 Care Connector 门户 —— POST /api/migrate 匿名 legacy 凭据校验面
# 用法: ./medisafe_api_migrate_unauth_probe.sh <tenant>.medisafe.com <REAL_IP>
#   例: ./medisafe_api_migrate_unauth_probe.sh tenant.medisafe.com 203.0.113.10
#
# 零副作用：只提交「不存在的探测账号 + 错误口令」，不建号、不改数据、不碰真实用户。
# 关键判据：OPTIONS 有 Allow + 精确路径 200/随机路径 401 + 请求体 98B/0B 结构差分。

set -u
HOST="${1:?usage: $0 <tenant>.medisafe.com <REAL_IP>}"
IP="${2:?usage: $0 <tenant>.medisafe.com <REAL_IP>}"
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'
PROBE_USER="probe$RANDOM$RANDOM@example.com"
PROBE_PASS="WrongPass!$RANDOM$RANDOM"

req() { curl.exe -sk --noproxy '*' --resolve "${HOST}:443:${IP}" -H "User-Agent: ${UA}" "$@"; }
# 打印: 状态码 / 字节数
code() { req -o /dev/null -w '%{http_code} %{size_download}' "$@"; echo; }

echo "=== [0] 读租户配置（判断该功能是否已被前端停用）==="
req -H 'Accept: application/json' "https://${HOST}/api/general-configuration" \
  | tr ',' '\n' | grep -Ei 'support_migration_to_cognito|user_pool_id|user_pool_client_id|region|mfa_required'
echo "  -> support_migration_to_cognito=false 而本接口仍匿名开放 = 废弃特权接口暴露"

echo
echo "=== [1] 路由存在性: OPTIONS /api/migrate ==="
req -i -X OPTIONS "https://${HOST}/api/migrate" | sed -n '1,12p'
echo "  判据: 200 + Allow: POST,GET,HEAD,OPTIONS"

echo
echo "=== [2] 阴性对照: 随机路径应为 401/0（排除 SPA catch-all 误判）==="
printf '  /api/zzz-noexist-9137 : '; code "https://${HOST}/api/zzz-noexist-9137"
printf '  /api/migrate (GET)    : '; code "https://${HOST}/api/migrate"
printf '  /api/migrate/ (GET)   : '; code "https://${HOST}/api/migrate/"
echo "  判据: 随机路径与 /api/migrate/ 均 401/0；/api/migrate GET 200 且约 16KB = SPA index（白名单放行、无 GET handler）"

echo
echo "=== [3] 结构差分 A: 空 JSON（缺字段 → 反序列化阶段失败）==="
req -i -X POST "https://${HOST}/api/migrate" \
  -H 'Content-Type: application/json' --data-binary '{}' | sed -n '1,15p'
echo "  判据: 400 + 约 98B application/problem+json, detail=Invalid request content."

echo
echo "=== [4] 结构差分 B: 完整 JSON（进入业务校验分支）==="
for i in 1 2 3 4 5; do
  printf '  try#%s: ' "$i"
  code -X POST "https://${HOST}/api/migrate" \
    -H 'Content-Type: application/json' \
    --data-binary "{\"username\":\"${PROBE_USER}\",\"password\":\"${PROBE_PASS}\"}"
  sleep 1
done
echo "  判据: 全部 400 且 Content-Length=0（0B 与 98B 分叉 = 已进业务层）；无 429/无锁定/无验证码 = 无限流面"

echo
echo "=== [5] XML 分支: 证明消息转换器映射到同一 DTO ==="
printf '  xml 缺字段 : '
req -X POST "https://${HOST}/api/migrate" -H 'Content-Type: application/xml' \
  --data-binary "<?xml version=\"1.0\"?><migrate><username>${PROBE_USER}</username></migrate>" \
  -o /dev/null -w '%{http_code} %{size_download}\n'
printf '  xml 完整   : '
req -X POST "https://${HOST}/api/migrate" -H 'Content-Type: application/xml' \
  --data-binary "<?xml version=\"1.0\"?><migrate><username>${PROBE_USER}</username><password>${PROBE_PASS}</password></migrate>" \
  -o /dev/null -w '%{http_code} %{size_download}\n'
echo "  判据: 缺字段 400/98（同一 detail） + 完整 400/0 → XML 转换器真实生效（XXE/DTD 面由该转换器承担）"

echo
echo "=== [6] 同形态候选对照（应全部 401/0，与随机路径同构）==="
for p in migration import export config internal status; do
  printf '  /api/%-10s: ' "$p"; code "https://${HOST}/api/${p}"
done
echo "  判据: 若某个也返回非 401，说明该租户有多个匿名 /api 端点，逐个按 [3][4] 做结构差分"

echo
echo "=== 结论判读 ==="
echo "[1] 有 Allow + [2] 随机路径 401 + [3]/[4] 98B→0B 分叉  ⇒ 匿名开放的 legacy 迁移校验端点"
echo "若 [4] 始终 98B（结构完整也被当非法内容）⇒ 未进业务层，不可判成立"
echo "若 [4] 在 support_migration_to_cognito=true 的租户上同样恒定失败 ⇒ 固定短路，降级为废弃路由暴露"