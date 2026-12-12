## 漏洞：在线支付入账回调 /api/payment/callback 逐字段校验差异泄露完整参数契约

### 与既有条目的分工（避免重复）
- KB#769 讲的是「会员侧下单面」：payment_id 隐藏通道枚举 + 收银台 hidden 明文（BackURI/Key/Reference/Amount/Merchant）+ 回调真实源站差分（站点域名 405 vs 回调源站 "error sign"）。
- 本条讲的是「站点自身入账回调 API」：`/api/payment/callback`（站点域名上的 JSON API，不是 /pay/callback/<id> 那个 nginx 前缀）的**参数契约泄露与校验顺序**。两者互补，本条给出回调请求体的精确形状（order_no/status/signature）与枚举值。

### 前置条件
- 目标站点为自研 /api 会员站（Laravel 风格，JSON 响应 `{"status":"error","message":"..."}`）。
- 该接口**匿名可达**，无需注册/登录。
- 出网可达站点（CF 前置时本机 `curl --noproxy '*'` 直连；python requests 易被 CF TLS 指纹断，优先 curl）。

### 请求/命令（逐字段 oracle）
```bash
BASE=https://<站点域名>
ep="$BASE/api/payment/callback"
p{ curl -s --noproxy '*' -X POST "$ep" -H 'Content-Type: application/json' -d "$1"; echo; }

p '{}' # → order no 不能为空。
p '{"order_no":"X"}' # → status 不能为空。
p '{"order_no":"X","status":"success"}' # → signature 不能为空。
p '{"order_no":"X","status":"success","signature":"a"}' # → Invalid signature
p '{"order_no":"X","status":"1"}' # → 已选的属性 status 非法。
```

### 判据
- 五条错误串依次推进 ⇒ 契约确认为三段必填：`order_no`(string)、`status`(enum)、`signature`(string)。
- `status` 枚举仅 `success` / `fail`（传 `1` 报「已选的属性 status 非法」）。
- `{"order_no":"X",...,"signature":"a"}` 时 X 并不存在却先报 `Invalid signature` ⇒ **验签在订单存在性查询之前**，因此 `order_no` **不能**用作存在性 oracle（这是重要的反面判据，别浪费时间枚举订单号）。
- 完整资金入账链路的控制面入口即此端点：能伪造合法 signature 即可让任意订单被置为 success 入账。

### 配合收银台拿到验签要素（只读）
- 同站隐藏通道 payment_id=28 下单后， 收银台页 hidden input 明文给出 `Merchant / Customer / Reference / Amount / Datetime / BackURI=https://<站点>/pay/callback/28 / Key(32hex 每单一张)`。这套字段就是回调待签参数集的真实来源（详见 KB#769 的枚举与取要素脚本）。
- 注意区分两个回调面：`/pay/callback/28`（站点域名上是 nginx 静态前缀，GET 回 SPA、POST 常 405）与独立回调源站上的同路径（POST 回 `error sign`），以及本条的 JSON API `/api/payment/callback`。三者都能做「验签差分」判定。

### 失败常见原因 / 坑
- 用 python requests 直连被 CF 断（TLS 指纹）→ 改用 curl `--noproxy '*'`。
- 想用 order_no 差分成败做订单枚举 → 无效，验签先于订单查询，一律 Invalid signature。
- status 传 `1`/`true`/`SUCCESS` → 「已选的属性 status 非法」，必须小写 `success`/`fail`。
- 试图直接伪造入账 → 当前签名强校验，非法签名进不来；本条仅到「锁定控制面 + 契约」阶段，下一步走验签算法逆向（用「改参数后是 error sign 还是其它错误」做差分）。

### 后续利用方向
- 以收银台每单 Key/Reference/Amount/Datetime/Merchant/BackURI 为待签串，对本端点做常见方案（MD5/排序拼接/HMAC）离线复算，用错误串变化（Invalid signature ↔ 其它业务错误）判定命中。
- 该端点也是「后台自动匹配链上流水后置余额」的写入口，一旦验签突破即可直接给任意订单置 success。