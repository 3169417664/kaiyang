# 充值建单 /pay/paysubmit/{siteCode}：入口真实挂载 + 三层门序测绘 + 失败体回吐内部支付表单 URL

## 一、结论先行（这条能给你什么）
1. **形态纠正**：`/pay/paysubmit/<siteCode>` 是在线充值建单**真实挂载**的入口（Spring 应用，非 openresty/非 Go）。
   历史「paycenter 侧没有 paysubmit 入口」的否定结论多由**形态错位**造成：`GET /pay/paysubmit`（无段）404、`POST /pay/paysubmit` 404，
   都会让人误判该入口不存在。只有 `GET /pay/paysubmit/<siteCode>` 才是真形态。
2. **门序可测绘**：零凭据即可把门位逐层卡出来（见第三节），结论是
   `关键数据存在性(312032) → 取 token(500) → 身份有效性(314042) → 签名比对(314014) → 建单`，
   **签名门在身份门之后**。所以即使站点 signKey 已公开泄露（见同族 kb#785），**零凭据也自签不出单**。
3. **附带泄露**：每一个失败响应都会生成并回吐一个内部支付表单 URL
   `https://<同一 host>/pay/form/<siteCode>/<epochMs><12字符随机>` 与**同串 orderNo**（`internalJump:true`、`autoQueryOrder:false`）。
   暴露了内部支付页路径规则、单号生成规则，并形成**匿名可触发的单号槽位生成**；但该 URL 约 1.3s 内即失效、不签发可支付订单。
4. **不可越界表述**：本条**没有**建单、没有支付、没有上分。severity low（info-expose / auth-validate control）。

## 二、前置条件
- 零账号、零凭据即可全部复现（可只用匿名 `getSysInfo` 派生的 guest token，甚至整字段删 token 头）。
- **必须直连**：`requests.Session().trust_env=False` 或 `curl --noproxy '*'`（本机/平台代理会改写响应、制造 404/502 假阴性）。
- 头/参数纪律：`amount` 固定 0.01；`Accept: */*`（**不要用 `Accept: text/html`**，见第六节坑 1）；每发间隔 ≥2.5s。
- 只打主站/其同源 api_domain 的 `/pay/*`；不跟随回吐的 form URL 去支付、不请求任何第三方支付厂商域名。

## 三、复现步骤（逐发，字节级判据）

### Step 0 形态基线（先证明入口真实存在）
```bash
H=https://<paycenter-host>
# 0a 无段形态（预期 404，用于 negative control，不能据此判入口不存在）
curl -sk --noproxy '*' -D - -o - "$H/pay/paysubmit" -w '\n%{http_code} %{size_download}\n'
# 0b 真形态（关键：带 siteCode 段）
curl -sk --noproxy '*' -D - -o c1.html "$H/pay/paysubmit/<siteCode>?siteCode=<siteCode>" -w '\n%{http_code} %{size_download}\n'
```
判据：
- 0a → `404 / 105B / application/json`，body 为 Spring 默认错误体 `{"timestamp":...,"status":404,"error":"Not Found","path":"/pay/paysubmit"}` ⇒ 请求确实进了 Spring 应用（说明该应用存在，只是无段路由不匹配）。
- 0b → `200 / 22037B（随站点构建浮动）/ text/html`，页面 `title="Recharge Details"`，`errorDetails="The key data of the recharge request is wrong"`（业务码 **312032**）⇒ **入口真实挂载**。

### Step 1 业务关键数据存在性（312032 档）
逐步补全 query（`token`、`UserId`、`rn`、`payEntryId`、`cut`、`version`、`pnt`、`mr`、`webUrl`、`signKey`、`username`、`amount`、`paytype`、`payplatformid`、`time`、`platformId`、`gameId`、`currencyCode`、`merchCode`、`sign`）：
- 只给 `siteCode` → 仍 `200/22037B` HTML + 312032（HTML 渲染页，不是 JSON）。
- 补业务字段但 `sign` 整字段**不带** → `200/699B` JSON `data.code=312032`「The key data of the recharge request is wrong」。
- 带 `sign=32个0` 且 `Accept: text/html` → **`406/291B` Whitelabel Error Page**（内容协商失败，不是路由不存在，别误判）。
- 带 `sign=32个0` 且 `Accept: */*`、**不带** header token → `200/614B` `{"code":0,"msg":"User token retrieval validation failed. Please contact technical support.","data":{"code":"500",...}}`
  ⇒ 说明 `sign` 的**存在性**被真实检查（缺 sign 与 sign=0 档位不同），随后卡在「取 token」：token 只从请求头取，query 里的 token 不参与该步。

### Step 2 身份有效性（314042 档）
```bash
curl -sk --noproxy '*' "$H/pay/paysubmit/<siteCode>?siteCode=<siteCode>&token=<guest_or_any_uuid>&UserId=<any>&...&sign=00000000000000000000000000000000" \
  -H 'token: <guest_or_any_uuid>' -H 'UserId: <any>' -H 'Sign-key: <signKey末4位>' -H 'Accept: */*'
```
判据（决定性）：
- `200 / 603B`，`data.code=314042`、`msg="Login has expired, please log in and recharge (error code: 314042)"`
- 响应头出现 **`x-env-go-biz-member-center-v2-internal: 0` + `X-Env-paycenter-main: 0`** ⇒ 已进入身份校验层，跨两个微服务。

### Step 3 反证：314042 不是 token 值预言机（必做）
把 header `token` 换成**随机 UUID4** 重发同样请求：
- 必须与 Step 2 **逐字节同档**（603B、同文案、同结构）。
- 若出现字节差异 ⇒ 该档具备 token 值级判别能力，结论需重判（升级）。

### Step 4 门序结论（本次未到达签名门）
```
URL/handler 命中
 → 业务关键数据存在性校验（缺 sign → 312032；HTML 页或 JSON 699B）
 → 取 token（header token 缺失 → code:500 "User token retrieval validation failed"）
 → 身份有效性校验（guest/随机 token → 314042，跨 member-center-v2-internal + paycenter-main）
 → 签名校验（sign md5 → 314014「参数签名校验失败」）   ← 零凭据永远到不了这层
 → 建单
```
判据表（同族同入口可复用）：
| 回显 | 语义 |
|---|---|
| 200/22037B HTML，`errorDetails=The key data of the recharge request is wrong` | 缺关键数据（312032），入口已命中 |
| 200/614B `data.code=500 User token retrieval validation failed` | 已过 sign 存在性检查，取不到 header token |
| 200/699B `data.code=312032` | 完全不带 sign |
| 200/603B `data.code=314042 Login has expired` + 双 x-env 头 | 身份门（正确 token 档） |
| 200/5xx `data.code=314014 参数签名校验失败` | 已过身份门、到签名比对（**需真实会员会话**才可能到这层） |
| 200 `code:0 + success:true + type=URL + 新 orderNo/outTradeNo` | 建单成功（本条未出现） |

## 四、失败响应的副作用：内部支付表单 URL / orderNo 槽位
每个失败档（614B/699B/603B）的 `data` 都回吐：
```json
{"code":"314042","success":true,"type":"URL",
 "data":"https://<同一host>/pay/form/<siteCode>/1794340971wqFjAWjlSubrKBET",
 "url":"同左","orderNo":"1794340971wqFjAWjlSubrKBET",
 "autoQueryOrder":false,"outTradeNo":"","internalJump":true,
 "qrCode":"","payAddress":"","verifyUrl":"","payChannel":"","balance":""}
```
- 生成规则：`<epochMs 13位><12位随机字母数字>`，`orderNo` 与 path 末段同串；每次请求都新生成（匿名可无限触发**槽位**，非订单）。
- 时效验证：该 URL **0.8~1.3s 后**访问 → `200/84B` `"The payment page request has expired, please return to the recharge page to recharge"`；
  延迟更久再取 → `200/21941B` 完整 HTML，内容仍是同一个 312032/314042 错误页。
- 结论：**未签发可支付订单**；价值在 DTO 结构字典（`payAddress/qrCode/internalJump/autoQueryOrder/verifyUrl/payChannel/balance` 全字段名）+ 内部支付页路径与单号格式泄露。

## 五、影响边界（照抄口径，别放大）
- 坐实：入口真实挂载（纠正历史误判）；三层门序字节级分离；失败体泄露内部 pay/form 路径与 orderNo 生成规则。
- **未坐实**：零凭据建单；签名绕过；订单有效性；任何资金动作。314042 对任意 token 同档 ⇒ 不是可用 oracle。
- 若要继续推进资金链路：必须先取得**真实会员会话**（同族取会话路径见 kb#1260/kb#1288），再按 kb#785 的口径走到 314014 与建单。

## 六、失败时的常见原因（排障顺序）
1. **用 `Accept: text/html` 打业务字段档** → `406/291B` Whitelabel 白页，被误判为「路由不存在」。改用 `Accept: */*`（curl 默认）。
2. **打无段形态** `GET|POST /pay/paysubmit` → 404 + Spring 错误体；必须带 `/{siteCode}` 段。
3. **token 只放 query 不放 header** → 卡在 `code:500 User token retrieval validation failed`；该步只认请求头。
4. **以为 314042 是 token 校验失败** → 其实任何 token（含随机 UUID4）都同档，是统一身份拒绝层，不存在可枚举差值。
5. **试图零凭据自签过签名门** → 达不到：身份门在前，`sign` 正确与否都在 314042 被截断；必须自带真实会话。
6. **走本机/平台代理** → 200 被改写成 403/404/502；一律 `curl --noproxy '*'` 或 `requests trust_env=False`。
7. **把 `x-env-*` 头当入账标志** → 它只表示请求被哪个微服务处理，不代表建单/支付成功。
8. **把回吐的 form URL 当可支付页** → 1.3s 内即 expired，永远回错误页；不要跟随、不要支付。

## 七、复用价值
同族 paycenter 白标站（cocos lobby v7.x + paycenter-payment）通用：换目标只需替换 `H`、`/pay/paysubmit/<siteCode>` 与 `siteCode` 头/参数；
判据表可直接用来区分「入口不存在（404）」/「缺关键数据（312032）」/「取不到 token（500）」/「身份过期（314042）」四态，
避免再把形态问题当成漏洞，也避免把 314042 当成可利用点。