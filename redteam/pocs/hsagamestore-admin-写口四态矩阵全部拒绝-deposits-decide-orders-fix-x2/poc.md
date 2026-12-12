# 负向情报：hsagamestore admin 写口四态矩阵全灭（intent#111731，2026-11-12）

## 前置（每次现取，勿抄死值）
```bash
BASE=https://hsagamestore.com
curl -s -A "$ARTEX_UA" "$BASE/" | grep -oE '/simg/[^"]*web2\.app\.[0-9a-f]+\.js' | head -1
# 本轮为 /simg/w2/web2.app.3b19091355.js (3,349,425B)
curl -s -A "$ARTEX_UA" "$BASE/simg/w2/web2.app.3b19091355.js" -o app.js
grep -oE '[0-9a-f]{64}' app.js | sort -u     # 唯一 64hex 即 X-API-Key（随构建轮换）
```
body 键必须从 **mini.app.js 内联管理面板**抄（`#hsa-depadm-js`、`hsaOrdCk`、SC 购买模块），app 主包里没有这些路径：
- `deposits/decide`: `Object.assign({id:id, action:act}, extra||{})`，extra=`{reason:...}` 或 `{days:Number, uid:...}`；approve 成功回包含 `new_balance`
- `orders/fix`: `{id: Number(id), action: a}`，a∈success/refund
- `x2/test-order`: `POST /api/admin/x2/test-order?uid=<uid>`，body `{product_id:_scBuy.pid, target:t, zone:z}`
- `gkx/sync`: `POST /api/admin/gkx/sync?uid=<uid>`，无 body

## 矩阵结果（body 用 id=999999999 / product_id=x2-999999，绝不 approve 真实单据）
| 端点 | nokey | 仅 key | key+非管理员真Bearer(313394324) | key+Bearer+伪造 initData & X-User-ID=5935660758 |
|---|---|---|---|---|
| POST /api/admin/deposits/decide | 403/23 | 403/23 | 403/23 | 403/23 |
| POST /api/admin/orders/fix | 403/50 | 403/23 | 403/23 | **403/48** Invalid Telegram initData signature |
| POST /api/admin/x2/test-order?uid= | 403/50 | 200/40 soft | 200/40 soft | **403/48** |
| POST /api/admin/gkx/sync?uid= | 403/50 | 200/33 soft | 200/33 soft | **403/48** |
| GET /api/admin/deposits/pending | 403/23 | 403/23 | 403/23 | 403/23 |

桶原文：403/23 `{"detail":"Admin only"}`｜403/50 `{"detail":"Access Denied. Invalid Authorization."}`｜200/40 `{"success":false,"message":"Admin only"}`｜200/33 `{"ok":false,"error":"admin only"}`｜403/48 `{"detail":"Invalid Telegram initData signature"}`

## 差分（零状态变更）
`GET /api/deposit/mine` balance 0→0、pending/decided 均 []；`GET /api/orders/latest` `[]→[]`，md5 288cf36f72d0 未变。

## 层序结论
1. decide / deposits/pending：admin 守卫在 X-API-Key 网关**之前**（无 key 也 403/23）
2. orders/fix、x2/test-order、gkx/sync：key 网关在前（无 key 403/50）
3. 三处写口在 key 与 admin 之间插了真 Telegram initData HMAC 验签（伪造恒 403/48），**X-User-ID 与 X-Telegram-Init-Data 均不构成身份旁路**

## 复用建议
- 不要再重复跑这五口的「非管理员身份」维度，已封口。
- 唯一残余旁路为 Telegram initData HMAC 的 bot token 泄露面（前端 bundle 未见），以及 decide/pending 那套装饰器顺序可能被同族其它路由复用，值得另立意图枚举。