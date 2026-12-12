## 结论（已实测证否）

端点：`POST https://sync.medisafeproject.com/api/1.0/user/password/reset`
（form-urlencoded，`Content-Language: en-US`；无鉴权、无验证码）

| 变体 | 请求体 | 响应 |
|---|---|---|
| 正控 | `id=<有效重置UUID>&password=<新>` | 200 / 16B / `{"resultCode":1}`（并 v3 login 200 证实生效） |
| v1 | `id=<账号邮箱>&password=<新>` | 200 / 16B / `{"resultCode":0}` |
| v2 | `id=<十进制userId>&password=<新>` | 200 / 16B / `{"resultCode":0}` |
| v3 | `id=<legacy authToken>&password=<新>` | 200 / 16B / `{"resultCode":0}` |
| v4 | `account=<邮箱>&password=<新>`（无 id） | 200 / 16B / `{"resultCode":0}` |
| v5 | `authtoken=<token>&password=<新>`（无 id） | 200 / 16B / `{"resultCode":0}` |
| v6 | `id=&password=<新>` | 200 / 16B / `{"resultCode":0}` |

- 正控响应 sha16 = `c9c98af5934d12b6`，六个变体全部同一 sha16 = `f8fa2d7a848db24c`，二元分叉干净，不是「恒 200 假成功」。
- 变体跑完后自控账号用正控新口令登录仍 200、用旧口令 401 `Wrong credentials` → 变体对库零副作用。

## 判据

- `resultCode:1` = 用该 id 设密成功；`resultCode:0` = id 非法/已消费/不属于本库。
- `account`、`authtoken` 参数被服务端完全忽略（与 staging 上既有认识一致，本条在生产库复核）。
- 因此唯一可用的「改任意账号口令」原语仍是：拿到该账号重置邮件里的 UUID。

## 用法

不必再测标识符替换（浪费时间）。要复现/复核只需：用任何自控账号触发 `GET /api/1.0/user/password/reset/request?account=<自控邮箱>`，从收件箱取 `resetpassword?id=<UUID>`，再用上表 v1–v6 打消费端，期望全 `resultCode:0`。