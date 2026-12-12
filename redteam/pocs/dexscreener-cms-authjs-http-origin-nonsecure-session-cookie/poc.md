# Auth.js(NextAuth v5) 登录 302 到 http 明文 origin + 会话 cookie 无 Secure + 无 HSTS → on-path 截获会话

## 适用 / 原理

目标登录面是 Auth.js（NextAuth v5，cookie 名 `authjs.session-token`），但应用自身把 origin / `callbackUrl` 配成 `http://`。
credentials 登录成功分支返回 `302 Location: http://<host>`（不是相对路径也不是 https），
同时 `authjs.session-token` 的 Set-Cookie **不带 Secure**；若 host 与 apex 都没有 `Strict-Transport-Security`，
浏览器就会真的跟随这个 302 以明文 HTTP 把 host-only 会话 cookie 发出去，
而明文请求在到达 Cloudflare 边缘后才被 301 升级回 https —— cookie 在边缘之前就已经在线路上明文可见。

判定链有三件套，缺一即证伪：
1. `Location` 是 `http://`（应用层配置错，非边缘行为）；
2. 会话 cookie 无 `Secure`（否则浏览器不会在明文请求里带它）；
3. 全站无 HSTS（否则浏览器内部先升 https，明文跳转不会发生）。

## 前置条件

- 目标 CMS/后台域可达，且 Auth.js 路由存在：`/api/auth/csrf`、`/api/auth/callback/credentials`、`/api/auth/session`、`/api/auth/providers`。
  常见于 Cloudflare Access 的 `/api` 前缀豁免（登录 API 免 Access 认证）。
- 一个可用的 credentials 身份。本例为 Firebase Auth：Firebase 项目 web API key 可从 CMS 前端匿名读取的打包文件里拿到，
  `POST https://identitytoolkit.googleapis.com/v1/accounts:signUp?key=<PUBLIC_WEB_API_KEY>` 任意邮箱自注册即得（无需邮箱验证）。
- **直连铁律**：`curl --noproxy '*'`；Python `requests(trust_env=False)`。平台录制的 mitm 代理会改写响应/TLS EOF，本类第一误报来源。
- 验证者要判定"可截获"，需处于受害者与边缘之间（同 Wi-Fi / ARP / 恶意 AP / ISP）；仅做配置判定则不需要。

## 复现步骤（bash / python 均可）

```bash
C=https://cms.example.com          # 换成目标 CMS 域
E='any-mail@example.com'           # 任意可自注册邮箱
P='<REDACTED>'                     # 自设口令

# 1) 取 CSRF（该路径通常被 Access 豁免）
curl --noproxy '*' -sS "$C/api/auth/csrf"
#    -> 200 {"csrfToken":"..."}

# 2) 登录：重点看 Location 的 scheme 与 Set-Cookie 是否缺 Secure
curl --noproxy '*' -sS -D - -o /dev/null \
  -X POST "$C/api/auth/callback/credentials" \
  -H 'Content-Type: application/x-www-form-urlencoded' \
  --data-urlencode "csrfToken=<CSRF>" \
  --data-urlencode "email=$E" \
  --data-urlencode "password=$P" \
  --data-urlencode "callbackUrl=$C/"
#    -> HTTP/2 302
#       location: http://cms.example.com            <-- 判据 1
#       set-cookie: authjs.session-token=eyJ...; Path=/; Expires=...; HttpOnly; SameSite=Lax
#                                                   ^ 无 Secure = 判据 2

# 3) 证明该 cookie 就是有效会话（否则只算 cookie 属性问题，不是会话劫持）
curl --noproxy '*' -sS "$C/api/auth/session" \
  -H "Cookie: authjs.session-token=<TOKEN>"
#    -> 200 {"user":{"email":"...","firebaseUID":"...","firebaseToken":"..."}}

# 4) 证明明文链路真实存在：明文请求先到边缘、才被 301 回 https
curl --noproxy '*' -sS -D - -o /dev/null http://cms.example.com/
#    -> HTTP/1.1 301 Moved Permanently
#       Location: https://cms.example.com/
#       Server: cloudflare
#    说明浏览器跟随 302 时，host-only 且非 Secure 的 cookie 已随明文请求发出。

# 5) 证明没有 HSTS 兜底，且 http scheme 是稳定配置
curl --noproxy '*' -sS -D - -o /dev/null "$C/" | grep -i '^strict-transport-security'   # 期望无输出
curl --noproxy '*' -sS -D - -o /dev/null "https://example.com/" | grep -i '^strict-transport-security'  # apex 同样无
curl --noproxy '*' -sS "$C/api/auth/providers"
#    -> ..."signinUrl":"http://cms.example.com/api/auth/signin/credentials"...  应用自身就配了 http
```

Python（requests）侧取 cookie 属性确认：

```python
import requests
s = requests.Session(); s.trust_env = False
r = s.post(f"{C}/api/auth/callback/credentials", data={...}, allow_redirects=False)
print(r.status_code, r.headers.get("location"))
for c in s.cookies:
    print(c.name, c.domain, c.path, c.secure)   # 期望 (..., '/', False) 即 secure=False
```

## 判据汇总

| 观察点 | 成立 | 证伪 |
|---|---|---|
| 登录 302 的 Location | `http://<host>` | `https://` 或相对路径 |
| 会话 cookie | 有 token 且无 `Secure` | 带 `Secure`，或名带 `__Host-` 前缀 |
| HSTS | host 与 apex 均无 | 任一有 `strict-transport-security`（含 includeSubDomains） |
| token 有效性 | `/api/auth/session` 回 user | 401/空 user（token 不可复用） |
| 明文口 | `http://` 301 回 https（先到边缘） | 明文口直接 200 时风险更大；连接被拒/TLS 层拒绝则需另行评估 |

## 常见失败原因

1. **走了代理/本地 mitm** → 响应被改写、`Location` 与 cookie 全变假；必须直连。
2. **只看 Set-Cookie 不验证会话** → 该 token 可能立即失效或不属于任何权限，需 `/api/auth/session` 回 `user` 才能称会话劫持。
3. **`__Host-` / `__Secure-` 前缀** → Auth.js 若配置了 secure cookie 前缀，则本条不成立（前缀强制 Secure/无 Domain）。
4. **浏览器已有 HSTS 缓存** → 即便服务端不发 HSTS，受害者浏览器可能历史上被别的策略升级过，实际不可截获（报告时标注前提）。
5. **明文口未开放** → 若 80 端口直接 RST/超时，浏览器根本发不出明文请求，风险降级为配置缺陷。

## 修复要点

- 应用层把 origin / callbackUrl 统一为 https（Auth.js 侧 `AUTH_URL`/`NEXTAUTH_URL` 或反代 `X-Forwarded-Proto` 透传）。
- 会话 cookie 强制 `Secure`，优先 `__Host-` 前缀。
- 全站（含 apex 与所有子域）下发 `Strict-Transport-Security: max-age=31536000; includeSubDomains`。