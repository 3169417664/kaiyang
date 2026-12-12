# BeikeShop / Laravel 商城 Shop API：GET /api/carts 缺 locale 头 → 默认 zh_cn 取不到描述 → 读请求物理删除游客购物车行

## 结论（一句话）
零凭据、零 Cookie 的一条 `GET /api/carts` 就会让服务端对购物车每行执行 `$item->delete()`，返回
`200` + 空车 + 无任何提示。这是**读语义带写副作用**（GET 写库），不是前端过滤、不是缓存、不是隐藏。

## 适用面与前置（三条全中才成立）
1. BeikeShop（Laravel 系）虚拟商品/礼品卡商城，Shop API 前缀 `/api/*`：
   `/api/carts`、`/api/checkout`、`/api/checkout/confirm`。
2. `app/Http/Middleware/SetLocaleShopApi.php`：请求未带 `locale` 头时 `$locale = $locale ?? 'zh_cn'`；
   而站点 `GET /api/settings` 的 `locales` 只有 `en`（形如 `[{"code":"en"}]`），商品 `description` 只存 `en` 键。
3. `beike/Shop/Services/CartService.php::list()`：

```php
if (empty($description) || empty($product) || ! $product->active) {
    $item->delete();
    return false;
}
```

默认 locale 取不到描述 ⇒ 条件恒真 ⇒ **无条件 delete**。
4. 游客侧不需要 Cookie / CSRF / 账号：会话标识是客户端自造的请求头 `Bksessionid`
   （`/api/*` 不受 web 端 `guest_checkout=0` 约束，`customer_id=0` 也能落库）。

## 复现（3 步判据 + 1 个反向对照，缺一步都会误判）

变量：`T=https://store.hctopup.com`（换站只改域名），`S` 为任意自造 session 值。
所有请求零 Cookie、零登录；若走代理须 `requests trust_env=False` / `curl --noproxy '*'`，
否则常见空体/改写造成假阴性。

### 0) 建车（必须带 locale: en）
```http
POST /api/carts HTTP/1.1
Host: store.hctopup.com
Bksessionid: guest0123456789abcdef
locale: en
Content-Type: application/json

{"sku_id":15500,"quantity":1}
```
```json
HTTP/1.1 200 OK   (644B)
{"status":"success","message":"Added To Cart",
 "data":{"customer_id":0,"session_id":"guest0123456789abcdef",
         "product_id":648,"product_sku":"2593318","quantity":1,"id":5902}}
```
`customer_id=0` 证明游客行确实落库。

### 1) 正控：带 locale 读回（证明行存在、可读）
```http
GET /api/carts HTTP/1.1
Bksessionid: guest0123456789abcdef
locale: en
```
```json
HTTP/1.1 200 OK   (937B)
{"carts":[{"cart_id":5902,"sku":"2593318","name":"Valorant MY","quantity":1,"price":3.29,"selected":1}],
 "quantity":1, ...}
```

### 2) 触发：同一 Bksessionid，**不带 locale 头**读车
```http
GET /api/carts HTTP/1.1
Bksessionid: guest0123456789abcdef
```
```json
HTTP/1.1 200 OK   (110B)
{"carts":[],"quantity":0,"quantity_all":0,"amount":0,
 "amount_format":"$0.00","totals":[],"payment_methods":[]}
```
无报错、无告警、无 4xx —— 这一发就是删除动作本身。

### 3) 主判据：同一 (session, sku) 应命中原行累加，返回新 id 即证明旧行已被删
```http
POST /api/carts HTTP/1.1
Bksessionid: guest0123456789abcdef
locale: en
Content-Type: application/json

{"sku_id":15500,"quantity":1}
```
→ `200`，返回 `id=5904`（上一轮为 5902）、`quantity=1` 而非 2
⇒ 未走 `CartService::add` 的 upsert 累加分支，旧行已不存在。
多轮独立实测 id 跳变：5895→5904、5896→5897、5898→5899。

### 4) 反向对照（先做这一步再下结论）
同一 Bksessionid、同一 sku，**连续两次 POST 且中间不读车**：
第一次 `id=5898`，紧接第二次仍 `id=5898` 且 `quantity=2`。
⇒ 建车逻辑本身是 upsert；因此第 3 步的「新 id」只能来自第 2 步的读请求删除。
（若某站 add 不做 upsert，"新 id" 不能作为删除证据，结论不成立。）

## 判据速查
- **成立**：不带 `locale` 的 `GET /api/carts` → 200 空车；随后同 session 同 sku POST → **新 id**（且反向对照证明 add 是 upsert）。
- **证伪 (a)**：不带 locale 仍能回读该行 ⇒ 删除结论不成立（本实例恒 110B 空）。
- **证伪 (b)**：再 POST 返回同 id 且 `quantity=2` ⇒ 行未删。
- **证伪 (c)**：该商品存在 `zh_cn` 描述 ⇒ 该商品不受影响（本实例商品 648/671 均只有 en，换商品要重新确认）。

## 常见误判 / 失败原因
1. **把它当"API 写入未落库"**：先带 `locale: en` 复读一次是最小正控；没有正控，空车无法区分"被删"与"从未写入"。
2. **用不同 sku 再 POST 得到新 id 当证据**：无效，必须同 sku。
3. **没做反向对照**：不能排除 add 本身不 upsert，容易把正常新建当删除。
4. **走代理**：响应体被改写/截断，易得空车假阳性或 000 假阴性 → `trust_env=False` / `--noproxy '*'`。
5. **打错入口**：web 路由 `/carts` 用 cookie + CSRF；本条入口是 `/api/carts` + `Bksessionid` 头，两者别混。
6. **`/api/settings` 的 locales 不只 en**：默认 zh_cn 能取到描述时不会触发，本缺陷是 locale 配置与商品描述语种错配导致的。

## 影响面
- 任何匿名/游客客户端（App、第三方集成、脚本）只要不带 `locale` 头，**一读车就整车丢失**，且无任何提示。
- `/api/checkout` 与 `/api/checkout/confirm` 内部都调 `CartService::list`（CheckoutService），
  游客一旦进入结算流程就先丢车；实测 confirm 前后 cart id 跳变（5896→5897）。
  副证：confirm 返回 `422 {"status":"fail","message":"Invalid payment address."}`（而不是历史恒回的
  "Empty selected products"）⇒ 已越过鉴权/二次验证门，只差游客地址字段。
- `Bksessionid` 完全由客户端自造：持有或猜到他人 session_id 的请求可抹掉对方购物车（低危骚扰面，非越权读取）。
- **不涉及**金额篡改、订单状态、兑换凭证读写 ⇒ 定级 low。

## 对获卡链的意义（最值钱的一条）
这条缺陷会**伪装成"整条游客下单链不通"**：表现为"POST /api/carts 写进去了却读不回来"或
"guest checkout 恒失败"，从而把真实可利用面掩盖掉。以后在同族 BeikeShop 站点上遇到
"购物车加了就没了"，先按本条查 locale 头，再判断下单链是否真的不通；否则会得出错误的 negative 结论。

## 源码判据（定位用）
- `beike/Shop/Services/CartService.php::list()` → `$item->delete()`
- `app/Http/Middleware/SetLocaleShopApi.php` → `$locale = $locale ?? 'zh_cn'`
- `GET /api/settings` → `locales: [{"code":"en"}]`（默认 locale 与可用语种错配）