# 增量：status 白名单 + /v1/b2c 命名空间枚举口径

## 一、status 枚举白名单（实测 30 个值，只有 4 个合法）

| status | stage | prod | 说明 |
|---|---|---|---|
| `ARCHIVED` | 200 / 73408B / 46 条 | 200 / 11816B / **10 条封顶** | 已知分支 |
| `REJECTED` | **200 / 16639B / 11 条** | 200 / 60B / 0 条 | 新增：含 rejectionReason |
| `GOAL_MET` | **200 / 24395B** | **200 / 1026B / 1 条** | 新增分支 |
| 空（不传） | 200 / 60B 空集 | 200 / 60B 空集 | status 实际是必填枚举 |

非法值统一 `400 {"error":"invalid status filter \"<X>\"","errCode":"BAD_REQUEST"}`（117~127B）：
PROD / ACTIVE / DRAFT / PENDING / APPROVED / VOTING / COMPLETED / WINNER / PUBLISHED / LIVE /
QUEUED / FAILED / EXPIRED / HIDDEN / DELETED / CANCELLED / SUBMITTED / IN_REVIEW / VOTING_OPEN /
IN_VOTING / LIVE_VOTING / OPEN / CLOSED / ALL / any / * / GOALMET / goal_met / GOAL-MET /
VOTING_EXPIRED / ADMIN_REMOVED / ACCEPTED / WINNING / SELECTED / FINALIST

→ 只测 `status=ARCHIVED` 会漏掉两个分支，其中 REJECTED 是**唯一带 `rejectionReason` 的分支**。

## 二、REJECTED 分支的增量数据面（stage）

11 条记录，`design.rejectionReason` 明文内部评审意见：
`"asdasd"` / `"asdasdas"` / `"Test is failed"` / `"not needed"` / `"Duplicate"` /
`'Not looking "GOOD"'` / `"Relin"` / `"asdmasd"` / `"sadmaskd"`
配套 `emailAddress`：relin.jacob@kgen.io（×7）、arindam.mitra@kgen.io（×3）、pankaj.telesara.gkmit@kgen.io（×1）
→ 从「泄露创作者邮箱」升级为「泄露平台内部驳回决策与评审人昵称」。

## 三、复现

```bash
H=https://stage-platform-kstore-crm.kstore.global
for st in ARCHIVED REJECTED GOAL_MET PROD APPROVED VOTING; do
  printf '%-10s ' "$st"
  curl -sS --noproxy '*' -m 20 -H 'storeId: kstore-global' \
       "$H/v1/b2c/creative-foundry/designs?status=$st&limit=200" \
       -o /tmp/o -w '%{http_code}|%{size_download}\n'
  head -c 90 /tmp/o; echo
done
# 取 rejectionReason
curl -sS --noproxy '*' -H 'storeId: kstore-global' \
  "$H/v1/b2c/creative-foundry/designs?status=REJECTED&limit=200" \
  | python3 -c 'import sys,json;[print(i["design"]["emailAddress"],"|",repr(i["design"].get("rejectionReason"))) for i in json.load(sys.stdin)["items"]]'
```

## 四、/v1/b2c/* 二级命名空间：全量枚举为阴性（重要负面情报）

54 个二级词 × {GET, POST 空体} + 16 个钱包/券码/令牌类词 × {PUT, PATCH 空体} = **140 请求**，在
stage 上 **140 条全部 `401|103`**，与随机路径基线 `{"error":"unauthenticated","errCode":"UNAUTHORIZED"}`
逐字节同形，**零偏离**：

users / profile / me / wallet / kcash / balance / transactions / credits / points / rewards / redeem /
redemption / vouchers / voucher / my / coupons / coupon / discounts / orders / order / cart / checkout /
payments / payment / gift-cards / giftcards / cards / codes / quests / quest / clans / referral /
referrals / earnings / payouts / kyc / notifications / sessions / tokens / auth / login / register /
uploads / assets / config / configs / catalogue / products / stores / admin / internal /
delivery-partners / physical-cp / fulfilment

prod 对照 82 请求：74×`401|111`、5×`404|19`、3×`400|102`（缺 storeId 头 / limit 越界）。

→ **结论：`/v1/b2c` 前缀本身不是漏挂面，不要再去枚举它**；漏挂只在 `creative-foundry/designs` 的 GET 读分支。

## 五、creative-foundry 三级子路由实测分布（stage）

| 路径 | 结果 |
|---|---|
| `designs` | 200 / 60B（无 status 时为空集） |
| `designs/{designId}` | **200 / 1052B（详情漏挂）** |
| `designs/{随机uuid}` | 404 / 122B `design ... not found` |
| `designs/{id}/votes` | 404 / 19B |
| `designs/{id}/like` | **405 + allow: POST, DELETE**（写分支已注册且有守卫） |
| `designs/{id}/like` POST/DELETE | 401 / 103B |
| `submissions` / `royalty` / `royalties` / `payouts` / `archive` / `creators` / `cohorts` / `configs` | 404 / 19B |
| `earnings` | 401 / 103B（守卫在位） |
| POST `designs` | 401 / 103B |

## 六、租户/环境隔离（阴性对照）

- detail/列表换 `storeId: kstore-india` 或 `ht-kstore-india` → 404 `RECORD_NOT_FOUND` / 200 空集
- 跨环境复用 designId → 404（两套独立库）
- 无 storeId 头 → 400（stage `storeID header is required` / prod `Invalid request`）
- designId 大写 / 截断 / 尾斜杠 / `/likes|/comments|/votes/me` → 全 404，无归一化绕过
- prod 的 limit 硬封顶 10，stage 允许 100 → 两台不同实现分支，数据量不可互推

## 七、证伪条件

- 任一 `/v1/b2c/<word>` 偏离 `401|103` → 二级命名空间结论推翻（有第二处漏挂）
- `status=REJECTED` 或 `GOAL_MET` 开始 400 → 白名单收窄，本条增量失效
- `designs/{id}` 对匿名返回 403 → 详情漏挂不成立