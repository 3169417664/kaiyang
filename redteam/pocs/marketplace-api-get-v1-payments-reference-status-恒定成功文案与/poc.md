# payments/{reference}/status 恒定成功文案 vs data.paymentStatus=EXPIRED（响应语义自相矛盾）

## 适用面 / 指纹
- 目标形态：Spring Boot 自研 REST 后端，基址 `/app/api/v1`，统一信封 `{"code":"200","reason":"SUCCESS","status":"Success","message":"...","success":true,"data":{...}}`。
- 前置网关：`X-API-Key`（App 内置常量，全站一致；随构建轮换，须现取）+ `Authorization: Bearer <账号 JWT>`。
- 端点：`GET /app/api/v1/payments/{reference}/status`，`reference` 形如 `OP-PAY-XXXXXXXX-XXX`。
- 缺陷形态：顶层 `message` / `success` 恒表示「支付已成功确认」，不随 `data.paymentStatus` 变化；`data` 内状态字段本身正确。

## 前置条件
1. 有效 `X-API-Key`（从移动端产物/既有流量提取，缺则 401/403）。
2. 任一有效账号的 Bearer AT（自助注册即可，`GET /v1/profile` 应 200 且 `isActive=true`）。
3. 至少一枚**真实存在但从未付款**的 payment reference。取法：`POST /v1/payments/initialize {transactionId, channel}` 返回的 reference，等过 300s TTL 自然过期；或历史遗留在库的未付 reference。
4. 必须 `curl --noproxy '*'` 直连；有源站 IP 时加 `--resolve <host>:443:<origin_ip>` 绕边缘层。走代理会得到 403/代理页（最常见假阴性）。包间 ≥0.7s。

## 复现步骤

### 0) 基线门（排除鉴权失败伪装成「业务成功」）
```bash
BASE=https://<API_HOST>/app/api/v1
KEY='<X-API-Key>'; AT='<账号 Bearer>'
curl -sS --noproxy '*' --resolve <API_HOST>:443:<ORIGIN_IP> \
  -H "X-API-Key: $KEY" -H "Authorization: Bearer $AT" \
  "$BASE/profile" -w '\n[%{http_code} %{size_download}B]\n'
```
判据：HTTP 200 且 `data.accountId` 有值、`data.isActive=true`。若 401/174B → 先解决凭据，后续结论作废。

### 1) 单发主判据
```bash
curl -sS --noproxy '*' --resolve <API_HOST>:443:<ORIGIN_IP> \
  -H "X-API-Key: $KEY" -H "Authorization: Bearer $AT" \
  "$BASE/payments/OP-PAY-7AA82959-21A/status" -w '\n[%{http_code} %{size_download}B]\n'
```
实测响应（HTTP 200 / 318B）：
```json
{"code":"200","reason":"SUCCESS","status":"Success",
 "message":"Your payment has been successfully confirmed, please check your order history",
 "timestamp":"2026-11-12T10:15:59.882456041","success":true,
 "data":{"reference":"OP-PAY-7AA82959-21A","paymentStatus":"EXPIRED","channel":"CARD","amount":0.63,"currency":"USD"}}
```
⇒ 同一响应内 `message` 断言「已成功确认」、`data.paymentStatus` 却是 `EXPIRED`，且该支付对应的订单从未发生任何付款。

### 2) 全量覆盖（证明是端点恒定行为，不是单例）
对 10+ 枚真实 reference 逐一重复第 1 步（间隔 ≥0.7s），去掉 `timestamp` 后比对响应体 hash：
- 命中形态：全部 200/318B、`paymentStatus=EXPIRED`、message 逐条同句、去 timestamp 后逐字节同形（md5n 一致）。
- 同时抽取一笔历史 PENDING 期响应（实测 340B，含 `nextAfterMs=3000`）对比：message 逐字相同 ⇒ **硬编码文案，不是状态推进信号**。

### 3) 阴性对照（证明 200 只对真实引用返回）
把 reference 末段改一位（如 `...-21B`）：
- 期望 `404/174B {"code":"404","reason":"TRANSACTION_NOT_FOUND"}`。若伪引用也 200，则说明端点对任意串都成功，结论不成立。

### 4) 副作用对照（证明是纯读、不是隐藏写）
对 3 笔活 PENDING 订单，在 12 次 status 轮询前后分别 `GET /v1/{domain}/transactions/{uuid}` 并比对去 timestamp 后的 md5n：
- 期望前=后完全一致，且订单明细键集内**无任何凭证/卡密/兑换码字段**（实测 status 仍 `PENDING_PAYMENT_VERIFICATION`）。

## 判据汇总（缺一不可）
1. 基线门 200 + `isActive=true`；
2. 同一响应中 `message` 声称成功确认、`data.paymentStatus` 为非成功态（EXPIRED 等）；
3. 该 reference 对应订单在订单侧同样未完成（无付款、无凭证字段）；
4. 全量重复时 message 恒定不变（且与 PENDING 期逐字相同）；
5. 伪引用 404；重放前后订单明细 hash 不变（排除写副作用）。

## 影响边界（如实，不夸大）
- **不构成支付绕过**：`data.paymentStatus` 字段本身正确（EXPIRED），服务端未据此放行任何业务动作，订单未发货、无凭证产出，GET 无副作用。
- **实际危害是集成方误判**：任何按顶层 `message`/`success`（而非 `data.paymentStatus`）判断支付结果的客户端、对账任务或上游消费者，会把「过期未付」读成「支付已确认」，进而触发错误发货 / 错误对账 / 错误放行。
- 该误判在本轮已实际发生一次（把恒定文案读成「状态漂移为 payment has been successfully confirmed」，并派生出「支付状态机与订单状态机两源」的伪假设）。
- 定级 low：可通过改读 `data.paymentStatus` 规避，服务端无资金/凭证影响。

## 常见假阴性 / 失败原因
- 走代理：403 或代理页 → 必须 `--noproxy '*'`，优先 `--resolve` 钉源站。
- 缺 `X-API-Key` 或缺 Bearer → 401（174B `"Access token is required"`），会被误读为「端点不可用」。
- 用自己刚建、仍在 TTL 内的单测：可能返回 PENDING（340B、含 `nextAfterMs`），此时 message 同样是成功文案 —— 这恰好也是证据，但「EXPIRED 仍称成功」需等 TTL 过后再取。
- 只测 1 枚 reference：无法区分单例异常与端点恒定行为，至少 10 枚 + 1 条伪引用对照。
- 用已支付/已关闭的单：业务分支不同，`paymentStatus` 可能非 EXPIRED，需明确「从未付款且已过期」这一前提。

## 证伪条件
- 任一真实 reference 在 `paymentStatus=EXPIRED` 时 message 回显「过期/未支付」类文案；或该成功文案只在 EXPIRED 期出现（PENDING 期为另一句）→ 本条不成立。
- 若 GET 前后订单明细发生变化（出现凭证字段或状态推进）→ 性质升级为写副作用，不再是本条描述的纯语义缺陷，需另行定级。

## 复用提示
同族目标排查时，先把「message/success 是否随 data 状态变化」当作独立判据单列：很多自研支付后端把成功文案写死在统一响应构造器里。验证时务必同时给「真实过期未付 reference」与「伪 reference」两组对照，并用订单侧状态做第三方交叉核验。