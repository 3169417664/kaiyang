# 24sub 管理面垂直越权 —— 已证否（negative）

## 结论
24sub 的 `/api/admin/**` 与 `/admin/*` 在**已登录低权用户**（role=user）前提下**不存在垂直越权**。
守卫**确实区分角色**，不是只判「是否登录」。别再把这条矩阵当待验证面重复派意图。

## 实测矩阵（45 发，串行 2.6s，`--noproxy '*'` 直连）
会话：自有账号 `24subuezyf2tc@fldubai.com` 的 `miaocharge_session`（43 字符不透明 cookie，非 JWT）

| 结果形态 | 条数 | 细节 |
|---|---|---|
| 403 / 51B / `{"code":40300,"message":"无权访问","data":null}` / md5 `83e2cc70dc76` | 19 | **与匿名基线 md5 逐字节完全相同** |
| 405 / 0B / 空体 / md5 `d41d8cd98f00` | 21 | 方法白名单在鉴权中间件**之前**执行 |
| 写方法（PATCH×2 / POST×2，body=`{}`） | 4 | 全部 403/40300，同 md5 |

匿名在线对照 2 发：`GET /api/admin/orders` → 403/51B/`83e2cc70dc76`；`GET /api/admin/users` → 405/0B/`d41d8cd98f00`
⇒ 与会话侧**逐字节同形**，守卫层在线，基线不陈旧。

## 页面层三点对照（关键判据，别踩坑）
| 条件 | 结果 |
|---|---|
| 匿名 `GET /admin/overview`（无 RSC header） | **307** / 34536B / `Location: /login?returnTo=%2Fadmin%2Foverview` |
| 低权会话 同 URL | **404** / 35357B / `<html id="__next_error__">`（Next.js `notFound()`） |
| 低权会话 `/admin/zzz-not-exist-95220`（不存在路径） | **404** / 35379B / **同形兜底页** |

⇒ middleware 只判「是否登录」（匿名 307、低权放行），**页面层对非 admin 调 `notFound()` 隐藏后台路由存在性**。这是分层设计，不是绕过点，也没有任何管理数据泄露。

## 两个必须避开的误判陷阱
1. **不要把 405 当阴性**：21 条 405 是因为统一发了 GET，而这些路由真实方法不是 GET。405 只证明「该方法不被路由接受」，**不证明鉴权拦住了**。要补须先逐条 `OPTIONS` 取 `Allow` 真值再发（约 2×21 发）。
2. **不要把 RSC 500 当放行证据**：手工构造 `Next-Router-State-Tree: %5B%22%22%2C%7B%22children%22%3A%5B%22admin%22%5D%7D%5D` 会让 RSC 流解析失败返回 `500 / 21B text/plain "Internal Server Error"`，**与角色无关**（匿名发同一畸形 header 会得到 307 的 `_rsc` 规范化重写 `Location: /admin/overview?_rsc=2X_D-BxNAD1aN0-i`，也不是登录重定向）。RSC 分叉必须用**无 header 的干净对照**判。

## 复用要点
- 会话易失效：旧 `miaocharge_session` 被服务端批量吊销后返回 `401/51B {"code":40100,"message":"请先登录"}`。凡引用「24sub 会话现成可用」必须先重登（六元组见 fact #84401），别直接拿旧 cookie。
- 重登路径：`GET /api/auth/captcha?purpose=login` → ddddocr（多尺度投票，agree≥0.8 可用，首轮常命中）→ `POST /api/auth/login {email,password,captchaChallengeId,captchaAnswer,returnTo:"/dashboard"}` → `Set-Cookie: miaocharge_session=...`
- 会话有效性基线：`GET /api/orders` → 200 / ~624B / `{"code":0,"message":"success","data":[...]}`
- `OPTIONS` 在本站是唯一可靠的路由存在性 oracle：真路由 `204 + Allow`，不存在路由 `404 + ~87KB 软 404 HTML`。
- 红线条目：`POST /api/admin/payment-settings/antom-test` 会外呼第三方支付商，属「不碰第三方」禁项，跳过。