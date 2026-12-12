# gptvip.pro 订单/发货凭证接口暴露面（阴性：双闸在位，取不到他人兑换凭证）

## 结论
订单/发货域 5 个此前未登记的 REST 端点在 `static.gptvip.pro`（主站同 deployment 别名）**真实挂载、零 Cookie / 零 Authorization 可达**，
但鉴权与业务校验下沉在 handler 内部：

- 守卫① **归属**：`orderNo` 必须与 `guestAccessToken` 配对（二者在 `POST /api/payment/checkout` 建单时成对下发）；
  错/缺 token 统一回 `{"code":-1,"message":"order not found"}` —— **不泄露订单存在性**。
- 守卫② **支付状态**：归属通过后仍要求 `status=paid`；未付回 `{"code":-1,"message":"order is not paid"}`。

实测只拿到上述两种拒绝，**未取得任何非本账号兑换凭证**。定性：设计性公开接口 + 守卫完整，不构成访问控制绕过。
「已购兑换凭证列表」面另行核实为不存在：`/Settings/payments` 带会话为空表、不含任何订单读取 action。

## 端点清单（全部同一 body 形状 `{"orderNo","guestAccessToken"}`）
来源：匿名可读前端 chunk `5f9c192784c8ff8a.js`（67,351B，`/pricing/starter-monthly` 详情页引用）。

| 方法 | 路径 | 用途 |
|---|---|---|
| POST | `/api/order/card-key` | 取订单卡密 |
| POST | `/api/order/delivery-voucher/confirm` | 发货凭证确认 |
| POST | `/api/order/delivery-voucher/activate` | 发货凭证激活 |
| POST | `/api/order/delivery-voucher/exchange` | 发货凭证兑换 |
| POST | `/api/order/delivery-voucher/exchange/result` | 兑换结果 |

## 前置
- 无需任何会话；这不是鉴权缺口 —— 参数校验/归属校验都在 handler 内完成。
- 需要目标订单的 `orderNo` **和** 其 `guestAccessToken`：知道订单号不等于能读凭证。
- 通道：直连 `https://static.gptvip.pro`，`curl --noproxy '*'`（或 requests `trust_env=False`）；走平台代理 TLS 不通，会假阴性。

## 复现步骤

### 0) 自建单，取双因子
```http
POST /api/payment/checkout HTTP/2
Host: static.gptvip.pro
Content-Type: application/json

{"product_id":"starter-monthly","recipient_email":"probe<rand>@qq.com","locale":"zh","payment_provider":"wechat"}
```
→ `200 {"code":0,"data":{"orderNo":"88688452036851724","guestAccessToken":"<REDACTED-UUID>","amount":16900,"status":"created"}}`

### 1) 正控：自己的单、未支付 → 命中状态闸
```http
POST /api/order/card-key HTTP/2
Host: static.gptvip.pro
Content-Type: application/json

{"orderNo":"88688452036851724","guestAccessToken":"<同上>"}
```
→ `200 41B {"code":-1,"message":"order is not paid"}`
（说明：token 已被认可、服务端已定位到订单，仅被支付状态拦截。）

### 2) 归属闸：错 token
```http
POST /api/order/card-key
{"orderNo":"88688452036851724","guestAccessToken":"11111111-2222-3333-4444-555555555555"}
```
→ `200 39B {"code":-1,"message":"order not found"}`
（与「订单不存在」同一文案 ⇒ 无存在性 oracle，orderNo 枚举无收益。）

### 3) 挂载探针：空 body
```http
POST /api/order/delivery-voucher/confirm
{}
```
→ `200 43B {"code":-1,"message":"orderNo is required"}`
（证明路由真实挂载、校验在 handler 内部，而不是 404。）

### 4) 同法套用到另外 3 个 delivery-voucher 路由（body 同形）

## 判据
- **取到凭证**：`code:0` 且响应含卡密/券码字段 —— 本轮 5 个端点均未出现。
- **归属校验在位**：错 token 与正确 token 都回 `order not found` → 停止 orderNo 枚举（无存在性差异）。
- **状态闸在位**：正确 token 回 `order is not paid` → 唯一继续路径是让订单真正变为 paid，属支付链路，不在本接口面。
- **路由挂载**：空 body 回参数必填错误（而非 404 / 空响应）。

## 常见失败 / 假阴性原因
- 走平台代理 → TLS 握手失败或响应被改写，必须 `--noproxy '*'`。
- 用主域 `gptvip.pro` 打 `/api/*` → Vercel Security Checkpoint 403（`x-vercel-mitigated: challenge`）；换 `static.gptvip.pro` 别名域（见 kb#27241）。
- 与同站其它订单面混淆：`/api/agent/checkout` 是代理等级建单（见 kb#27419）、`/api/order/lookup` 是匿名订单回读；不要拿它们的结果推断本组接口。
- 只发空 body 看到 `orderNo is required` 就判「接口不存在」—— 恰好相反，这是 handler 已挂载的证据。

## 复用价值
- 端点清单可直接用于同模板代充站/发卡站的「凭证面」测绘（先看是否有归属+状态双闸）。
- 该目标「获取兑换凭证」方向在**本接口面已证否**；后续预算应转向支付状态机（paid 如何被写入）与后台发货面，而不是继续枚举 orderNo。