# /admin/login.php 无任何对抗 + admin_session 可固定

## 对抗面盘点（逐项实测为空）
| 对抗手段 | 结果 |
|---|---|
| 失败次数锁定 | 无（连续失败 30+ 次仍可继续，响应时间恒定） |
| 图形/算术验证码 | 无（表单只有 username/password 两个字段） |
| 速率限制 | 无（无 `X-RateLimit-*`，每秒 10 次无 429） |
| IP 封禁 / 延迟递增 | 无（换不换 XFF 都一样） |
| 登录成功后 session 轮换 | 无（见下） |

## Cookie 固定
登录前后 `admin_session` 值不变：**客户端自选 20 位 SID，服务端 20/20 原样采纳**。
```
GET /admin/login.php HTTP/1.1
Cookie: admin_session=aaaaaaaaaaaaaaaaaaaa
```
→ `Set-Cookie: admin_session=aaaaaaaaaaaaaaaaaaaa`（原样回吐）；登录成功后仍未轮换。

## 组合效果
「无锁定 + 无限速 + 无验证码 + SID 可固定」四件套 ⇒
① 可离线/在线字典高速爆破；② 若管理员被诱导带上攻击者的固定 SID 登录，
攻击者用同一 SID 直接接管会话（无需知道口令）。

## 失败常见原因
- 别去找 hidden CSRF token：本后台没有该字段；
- 401 与 302 的 body 都是 ~1.6KB HTML，判据用 `Location` 头而非 body 长度；
- 通过 mitm 代理访问会 000，必须 `--noproxy '*'`。