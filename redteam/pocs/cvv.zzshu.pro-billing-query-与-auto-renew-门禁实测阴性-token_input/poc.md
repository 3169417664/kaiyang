# 契约（0 请求离线还原自 /root/artex/data/tasks/207/i117320/cvv_index.js, 1,143,082B）

```js
// axios 实例 baseURL 默认 "/api"
async function d1(e)   { const {data:t}=await zg.post("/tools/billing/query",     {token_input:e});  return t.result }
async function cae(e,t){ const {data:n}=await zg.post("/tools/billing/auto-renew",{token_input:e,action:t}); return n.result }
async function dae(e,t){ const {data:n}=await zg.post("/tools/billing/invoice-file",{slug:e,file_type:t}); return n.url }
// auto-renew 调用处 action 取字面量：P==="enable" ? "enable" : "disable"
```

**关键：query 与 auto-renew 的 body 里没有 slug、order_no、plan、renew 任何字段。**slug/file_type 只属于第三个端点 `/api/tools/billing/invoice-file`。所以「按 slug/orderNo 回吐他人账单」在这两个端点上根本不成立——唯一身份键就是 `token_input`（ChatGPT Session JSON 或 access token），即凭据本身即鉴权对象。

响应消费字段：`result.profile.email/name/plan_type`、`result.subscription.auto_renew/will_renew/status/cancel_at_period_end`、`result.payment_method.channel.label/brand/last4`、`result.invoices[].slug/amount/status/invoice_pdf_url/receipt_pdf_url`、`result.count/notice`。

# 门禁顺序（实测）

`billing/query`：Pydantic 必填(422 missing body.token_input) → token 内容判定(401/55B「Token 已过期或无效，请重新获取」)

`billing/auto-renew`：Pydantic 必填(422，token_input 与 action 同为 required) → **action 枚举硬白名单(400/48B「action 只能是 enable 或 disable」，空串亦拒且不回落默认值)** → token 解析取 account id(400/95B「无法确定账号 ID，无法操作订阅（请确认 token 含 account 信息）」) → 上游 ChatGPT 登录态校验(401/61B「登录态已失效或无效，无法取消订阅」)

两个端点都**没有会话级鉴权门**（0 条 401/403「未登录」），与本站 /api/user/* 家族一致。

# 阴性判据（证伪条件）

若 query 对任一自造 token 返回 200 且 body 含 profile.email / payment_method.last4 / invoices[]；或 auto-renew 对自造 token 返回 success 或 status 变更（非 400/401）→ 本阴性结论作废。实测两个条件均未出现。

token 格式完全不做本地判别：裸随机串与格式合法的 alg=none JWT 返回逐字节同 sha（7f771eb29708b2cf），说明服务端不信任客户端签名，也不存在「本地签发绕过」。

# 同运营方三套实现门禁强弱排序（按「零凭据可达深度」从弱到强）

1. `card.zzshu.pro /api/public/tools/subscription-lookup` 等 — 无任何门，空 session_raw 直接回 400「请粘贴 Session JSON」，进业务层最深
2. `card.zzshu.pro /api/v1/third-party/orders/direct` — X-API-Key 非空门排在第 7 步之后，可穿到卡字段 Schema 与卡库分配
3. `cvv.zzshu.pro /api/tools/billing/query` — 无会话门，Pydantic → 401
4. `cvv.zzshu.pro /api/tools/billing/auto-renew` — **本站最严**，多一道 action 枚举硬白名单，且须 token 内解出 account id 才到上游校验
5. `cvv.zzshu.pro /api/tools/billing/invoice-file` — 唯一接受 slug 的端点，slug 校验为长度/字符集白名单（>256 或含 " ' . 即 400/37B「账单文件标识无效」），合法格式一律 404/43B「未获取到账单文件链接」

# 唯一剩余变量（交给规划者）

`billing/invoice-file` 是这条链上唯一还活着的格子：一旦拿到一个真实 invoice slug（来源候选：InvoiceRegistrationView / OrderDetailView 的 SSR 渲染、客服截图、他人分享的发票链接、订单页 HTML），大概率凭 slug 直出 PDF 直链且无归属校验。无真实 slug 时不要枚举——会命中真实数据且留枚举噪音。

# 不建议再做的事

- 不要再对 query / auto-renew 发自造 token 探「是否回吐账单」——已 8 发证明零 200。
- 不要试本地签发 JWT/自造 Session 绕过——服务端不信任客户端签名，且最终卡在访问上游。
- 不要用 slug 打 query 或 auto-renew——这两个端点不接收 slug。