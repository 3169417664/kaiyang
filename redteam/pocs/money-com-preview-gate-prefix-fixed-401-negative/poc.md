# money.com /preview 门：阴性封口（别再重复逐个试 cookie / 头 / query）

## 判定
`POST|PUT|DELETE|PATCH /preview/post/<任意 id>/` 与 `/money/preview/post/<任意 id>/`
→ **恒 401 + 64B** 文本 `Apologies, but the page that you are accessing is not available.`
（响应头 `x-powered-by: Express`，**无** `WWW-Authenticate`，`access-control-allow-origin: *`）

同一路径方法分层：
- GET/HEAD → `x-powered-by: Element`，404 / 162374B 旧 NotFound 壳
- OPTIONS → 200 / 8B，`Allow: GET,HEAD`
- POST/PUT/DELETE/PATCH → `x-powered-by: Express`，401 / 64B

前缀级：`/preview/`、`/preview/foo/`、`/money/preview/foo/` 同样 401/64；
`/previewx/`、`/zzz` 未命中 → 302/110 跳 `/_404/`。

## 已证无效的候选（别再试）
cookie：`__mut=dummy`、`preview=1`、`connect.sid=test`
认证头：`Authorization: Bearer test` / `Basic dGVzdDp0ZXN0` / `Basic money:money`
指纹头：`X-Requested-With`、`Referer`(self/root)、`Origin`、`X-Preview`、`X-Element-Preview`、`Accept: application/json`
方法：`X-HTTP-Method-Override: GET`、`?\_method=GET`、`PUT`、`DELETE`
query：`?preview=true`、`?draft=true`、`?token=`、`?secret=`、`?format=json`
内网伪头：`X-Forwarded-For: 127.0.0.1` / `10.0.0.1`、`X-Real-IP: 127.0.0.1`
URL 重写：`X-Original-URL` / `X-Rewrite-URL` / `X-Forwarded-Prefix`（打到 `POST /` 无效果）
id 变形：`1`、`d`、`dd`、`abc`、`999999999999`、`.json` 后缀

## 判据（阴性）
所有变体状态码/长度/正文/头均一致 → 这是**固定模板拒绝**，不是"参数不对"。
真钥匙若存在，只可能在 **POST body**（本次硬约束只允许空体）或 Element 编辑器内部签名头/cookie。

## 相邻可用面（换维，不是本条）
- `POST /` 及任意非 `/preview` 路径会触发旧 React15 SSR：200 / 248735B，含 `data-reactroot`。
  同一条旧 Express 渲染管线仍在线且接受空体 POST，值得测 body 驱动的 draft/preview/模板分支。
- `staging.money.com` 的 draft 语义是 `?draft=true`（Basic money:money 后 301 → `...?draft=true`），
  但 staging 本身没有 `/preview/post` 路由（404/162482）。
- `secure.money.com/challenge/homebuyer/sign-up` 已 301 → `vault.money.com`（Rails/Passenger，ELB 13.216.4.79），
  旧的无校验造号路径在 vault 上返回 3856B Rails 404 壳（通道下线），造号需另找入口。
