# ServerFn confirm-payment 缺失托管注资前置校验（PENDING → PAYMENT_VERIFIED）

## 适用面
把 P2P / 担保交易状态机拆成「前端 ServerFn 推进状态（`/_serverFn/<hash>`，seroval 编码 body，头 `x-tsr-serverFn: true`）+ Supabase PostgREST 存 trades」的平台。
状态推进函数只校验调用者角色（该笔 trade 的 seller），不校验推进所依赖的托管注资事实（`escrow_funded` / `trade_escrow_locks` 预留行）。

## 前置条件（缺一不可）
1. 从主站前端 bundle 取 Supabase URL + 公开 anon JWT（随构建轮换，勿抄死值）：
   ```bash
   curl -sk "https://<FRONTEND_HOST>/" | grep -oE 'assets/[^"]+\.js' | head -5
   curl -sk "https://<FRONTEND_HOST>/assets/<chunk>.js" \
     | grep -oE 'https://[a-z0-9]+\.supabase\.co|eyJhbGciOiJIUzI1NiIsInR5cCI6I[A-Za-z0-9._-]+'
   ```
2. 从主站客户端 chunk 取两个 ServerFn hash（同样随构建轮换，**不要抄本文的旧值**）：
   - confirm-payment（seller 确认收款）
   - release（真正放币 / 发卡）
3. 两个自助注册普通账号（`user_roles.role=user`）：seller / buyer，均完成邮箱验证。
4. 一笔**从未注资**的自建订单：seller 持 sell offer，buyer 用 `p2p_open_trade` 下单；
   基线必须是 `escrow_funded=false` 且 `trade_escrow_locks` 无对应行。
5. seller 的 **aal2** 会话（该 ServerFn 要求 2FA）。Supabase GoTrue `/auth/v1/factors` 允许 aal1 会话自助注册 TOTP
   并当场回吐 secret，可自签 aal2（手法见 kb#979）。

## 步骤 0：基线（订单从未注资）
```
GET /rest/v1/trades?id=eq.<TRADE_ID>&select=status,state,payment_status,escrow_funded,escrow_funded_at,seller_confirmed_at,released_at,completed_at
apikey: <ANON>        Authorization: Bearer <SELLER_AAL1>
→ 200 [{"status":"paid","state":"PAYMENT_MARKED","payment_status":"BUYER_MARKED_PAID",
        "escrow_funded":false,"escrow_funded_at":null,"seller_confirmed_at":null}]
```
同单 `trade_messages` 里的系统消息是产品侧判据旁证：
「Escrow is NOT funded yet. The vendor must deposit and fund ... before the buyer sends any payment.
Do not pay until this chat confirms escrow is funded.」

## 步骤 1：zod 契约收敛（确认参数名）
```
POST /_serverFn/<CONFIRM_HASH>   空 body {}
→ 200 {"result":"<UNDEFINED>","error":{"$error":"[{... \"path\":[\"tradeId\"] ...}]"},"context":{}}
```
⇒ 契约是单键 `{"tradeId":"<uuid>"}`；release 的 hash 同构（同为 `tradeId`）。

## 步骤 2【核心】seller 在未注资订单上确认收款
```
POST https://<FRONTEND_HOST>/_serverFn/<CONFIRM_HASH>
Content-Type: application/json
x-tsr-serverFn: true
Origin: https://<FRONTEND_HOST>
Authorization: Bearer <SELLER_AAL2>

{"tradeId":"<TRADE_ID>"}
→ HTTP 200 {"result":{"ok":true},"error":"<UNDEFINED>","context":{}}
```

## 步骤 3：读回坐实（不能只看 ok:true）
```
GET /rest/v1/trades?id=eq.<TRADE_ID>&select=state,payment_status,escrow_funded,released_at,completed_at,seller_confirmed_at
→ 200 [{"state":"PAYMENT_VERIFIED","payment_status":"PAYMENT_CONFIRMED",
        "escrow_funded":false,"released_at":null,"completed_at":null,
        "seller_confirmed_at":"<ts>"}]
```

## 步骤 4：第二道门 —— 放币被业务拒（说明影响边界）
```
POST /_serverFn/<RELEASE_HASH>   Bearer <SELLER_AAL2>   {"tradeId":"<TRADE_ID>"}
→ 200 {"result":{"ok":false,"reason":"Escrow reservation mismatch"},"error":"<UNDEFINED>"}

同 hash 用 aal1  → reason="Verify your authenticator code (2FA) to release crypto."
同 hash 无 Authorization → "Unauthorized: No authorization header provided"
```

## 步骤 5：交付判据（阴性，必须做）
```
GET /rest/v1/gift_card_verifications?trade_id=eq.<TRADE_ID>   → []
GET /rest/v1/trade_escrow_locks?select=*                       → []（全表行均与该 trade 无关）
GET /rest/v1/trade_messages?trade_id=eq.<TRADE_ID>             → 仅系统消息 + 探测文本，无卡号/凭证
```

## 归属对照（证明不是「谁都能推」）
```
confirm 用 buyer token    → {"error":{"$error":"Only the seller can confirm payment"}}
confirm 无 Authorization  → "Unauthorized: No authorization header provided"
```
⇒ 缺陷面是「状态推进缺托管注资前置校验」，不是「无鉴权」。

## 判据汇总
| 检查 | 期望（成立） |
|---|---|
| confirm 对 escrow_funded=false 返回 ok:true | ✅ |
| trades.state 落库 PAYMENT_VERIFIED / payment_status=PAYMENT_CONFIRMED / seller_confirmed_at 有值 | ✅（读回） |
| escrow_funded 仍 false、trade_escrow_locks 无对应行 | ✅ |
| 交付物（卡号 / 凭证 / 交付消息） | ❌ 无 → 定级 medium |
| release 在 aal2 后被 "Escrow reservation mismatch" 拒 | ✅（第二道业务门有效） |

## 与同族条目的组合
- kb#982（`p2p_mark_paid`，buyer 侧）：零付款把订单推到 PAYMENT_MARKED。
- 本条：零注资把订单推到 PAYMENT_VERIFIED。
- 两条串起来 = 「订单状态篡改可一路推进到待放币」；剩余硬门只有 2FA（kb#979 可自签 aal2）
  与 `trade_escrow_locks` 预留行必须存在（authenticated INSERT 被 403 / 42501 拒）。

## 失败时的常见原因
- `Server action not found` / 404：ServerFn hash 随构建变化，重新从前端 chunk 取。
- 400 zod `expected string`：body 必须是 `{"tradeId":"<uuid>"}`，且带 `Content-Type: application/json` + `x-tsr-serverFn: true`。
- `Only the seller can confirm payment`：token 用成了 buyer。
- `Verify your authenticator code (2FA)`：token 只是 aal1，先自签 aal2。
- `Escrow reservation mismatch`：这是**预期**的第二道门，不是本次失败；说明只有状态位被推进，没有产出交付。
- 读回 state 未变：确认 ServerFn hash 正确，且该单确实属于该 seller/buyer 组合。

## 影响与修复
- 影响：一笔零资金订单在账面获得「已收款并核验」的合法状态，污染 seller 队列与争议证据（state 对卖家不利）。
- 未换来卡号/资金：真正的放币 ServerFn 仍校验 escrow reservation 行。
- 修复：confirm-payment 在推进前校验 `escrow_funded=true` 且 `trade_escrow_locks` 存在对应预留行；
  状态迁移用 DB 侧约束/触发器兜底，而非只靠 ServerFn 应用层判断。