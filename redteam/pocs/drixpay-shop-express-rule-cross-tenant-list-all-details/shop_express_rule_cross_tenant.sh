#!/usr/bin/env bash
# 供应链商城 运费模板接口「登录即可跨租户读」验证脚本
# 用法: bash shop_express_rule_cross_tenant.sh <TOKEN> [BASE]
#   TOKEN: shop 接受的用户 JWT（裸 token，不加 Bearer；匿名注册 api-c 邮箱账号即得）
#   BASE : 默认 https://shop.dxpayapp.com
# 全程只读（两个 POST 都是查询），不改任何状态。
set -u
TOKEN="${1:-}"
BASE="${2:-https://shop.dxpayapp.com}"
if [ -z "$TOKEN" ]; then
  echo "用法: bash $0 <TOKEN> [BASE]"; exit 1
fi
CURL="curl -sS --noproxy '*' --http1.1 --max-time 20 -H User-Agent:Mozilla/5.0"

echo "===== 0. 身份基线（应看到 role=user，不是 admin）====="
$CURL -H "Authorization: $TOKEN" "$BASE/user/get-user-data" | head -c 400; echo

echo
echo "===== 1. 负对照：不带 Authorization（应 401 token不能为空）====="
$CURL -X POST -H 'Content-Type: application/json' \
  -d '{"pageNum":1,"pageSize":10}' "$BASE/express-rule/list-all" | head -c 300; echo

echo
echo "===== 2. 跨租户列表：带裸 token 翻 100 条 ====="
$CURL -X POST -H "Authorization: $TOKEN" -H 'Content-Type: application/json' \
  -d '{"pageNum":1,"pageSize":100}' "$BASE/express-rule/list-all" -o express_list100.json
echo "size=$(wc -c < express_list100.json)B"
python3 - <<'EOF' 2>/dev/null || head -c 500 express_list100.json
import json
d=json.load(open('express_list100.json'))
data=d.get('data') or {}
print('code=',d.get('code'),'total=',data.get('total'))
rows=data.get('list') or []
uids=sorted({r.get('userId') for r in rows})
print('当页条数=',len(rows),'涉及 userId 数=',len(uids))
print('样例:',[(r.get('id'),r.get('userId'),r.get('name')) for r in rows[:3]])
print('判据: total 远大于自己账号的模板数，且 rows[].userId 全非本账号 => 跨租户读成立')
EOF

echo
echo "===== 3. 定向读取指定商户模板明细（body 为裸 id 文本！）====="
# id 取自上面列表 list[].id，或未鉴权 /product/list|/product/details 返回的 expressRuleId
RID="${3:-906755581723803648}"
$CURL -X POST -H "Authorization: $TOKEN" -H 'Content-Type: text/plain' \
  --data "$RID" "$BASE/express-rule/details" | head -c 800; echo
# 判据: 200 {"code":0,"data":{"id":"<RID>","userId":"<别人>","name":"包邮","expressRuleSubList":[{...}]}}

echo
echo "===== 4. 辅助：未鉴权商品面取 expressRuleId 做 id 来源 ====="
$CURL -H 'Content-Type: application/json' -d '{"pageNum":1,"pageSize":3}' "$BASE/product/list" | head -c 500; echo
