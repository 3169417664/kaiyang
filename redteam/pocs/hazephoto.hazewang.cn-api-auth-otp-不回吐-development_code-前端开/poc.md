## 结论
阴性。生产 /api/auth/otp 不存在 development_code 回吐路径，前端该分支是本地开发遗留代码。

## 请求契约（离线自 JS 还原，0 请求）
- `POST /api/auth/otp`，body `{phone, purpose}`，purpose 枚举仅 `login` / `change_phone`
- 成功响应字段：`challenge_id`、`retry_after`（前端读取），`development_code` 为可选
- 登录校验：`POST /api/auth/verify` body `{phone, challenge_id, code}`
- 请求封装：非 GET/HEAD/OPTIONS 若 csrf_token 非空则加 `X-CSRF-Token`；`credentials: include`；路径自动补 `/api` 前缀；csrf_token 由 `GET /api/auth/session` 响应的 `csrf_token` 字段提供（明文在 body）
- openapi.json 只覆盖 /api/v1/* 业务接口，auth/* 契约只能从 JS 取

## 实测证据（5 发，串行 ≥8s）
| # | 请求 | 结果 |
|---|---|---|
| 1 | 无凭据 `{"phone":"13900000000","purpose":"login"}` | 503 / 46B `{"detail":"阿里云短信凭据尚未配置"}` |
| 2 | A 会话+CSRF `{"phone":"13900002182","purpose":"change_phone"}` | 503 / 46B 同款 |
| 3 | `GET /api/auth/otp` | 405 / 31B `{"detail":"Method Not Allowed"}` |
| 4 | `POST {}` | 422 / 88B `loc:["body","phone"]` Field required |
| 5 | 无凭据 `purpose=change_phone` | 401 / 25B `{"detail":"请先登录"}` |

- `GET /api/auth/session`（A 会话）→ 200，`"sms_mode":"aliyun"`、`"login_code_enabled":true`、`email_auth.provider=brevo`
- 5 个响应体键集合均只有 `detail`，**无 development_code**

## 层序判读
422(字段校验) → 401(鉴权，仅 change_phone) → 503(短信 provider)。合法 body 确实穿过校验进入真实发码 handler，首步即因生产未配置阿里云凭据抛 503。sms_mode=aliyun 佐证非 mock/dev 通道。

## 复用提示
- 不要再用 purpose=login/change_phone 期望拿到明文 OTP
- 若目标后续补齐阿里云凭据，该端点行为会变为真实发码，需重测（当前属短信功能不可用，是可用性缺口不是漏洞）
- `/auth/verify` 在无有效 challenge_id 时无法构造校验，其归属校验/重放面未测，可另派
- `/auth/session` 把 csrf_token 明文放 body，值得评估是否存在 CSRF 敏感写口