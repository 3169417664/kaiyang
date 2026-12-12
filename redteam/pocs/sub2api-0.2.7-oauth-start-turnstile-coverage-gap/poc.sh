# Sub2API 0.2.7 OAuth 起点端点未纳入 Turnstile 闸门：`/api/v1/auth/oauth/{github,linuxdo}/start` 可匿名触发 302

## 0. 一句话

Sub2API 0.2.7 的登录页对 `/api/v1/auth/login` 强制 Turnstile（缺 token 直接 `TURNSTILE_VERIFICATION_FAILED`），但两条 OAuth 起点端点 `/api/v1/auth/oauth/github/start` 与 `/api/v1/auth/oauth/linuxdo/start` **完全没有校验 Turnstile**，匿名请求即可拿到 302 跳转与 `email_oauth_state` / `oauth_pending_browser_session` Cookie。

**但这不是可利用的登录绕过**：`state` 在回调处被严格校验、`redirect_uri` 由服务端固定、本轮未取得任何 JWT，管理端路由仍 401。定性是**人机校验覆盖面缺口（coverage gap）**，不是认证绕过。

## 1. 与既有条目的关系（先看，别当新洞重打）

- kb#480 / #484 / #487 / #27258：Sub2API 的弱口令、发验证码、兑换码 oracle —— 都是**认证数据面**问题。
- kb#485：Sub2API 明文 HTTP / 缺 HSTS —— 传输层。
- kb#27423：cbshs.com 站族的跨应用 SSO —— 不同产品（Tools Share/GMITM），不是 Sub2API。
- kb#27607 / #27705 / #1057 等：Turnstile 在**其他产品**上的参数位置/action 绑定绕过 —— 本条**不是绕过**，只是「某条路由没挂闸」，别按那类结论写。

## 2. 前置条件

- 目标是 Sub2API 0.2.x（`GET /api/v1/settings/public` 存在且返回 `turnstile_enabled`）。
- 零账号、零 Cookie；`curl -sk --noproxy '*'` 直连（走平台 mitm 代理对该站族常 TLS 断连，是本类第一假阴性来源）。
- 需要保留响应头与 Cookie jar（`-D -` + `-c jar.txt`），判据全在 302 的 `Location` 与 `Set-Cookie` 里。

## 3. 步骤与判据

### S0 基线：证明登录口确实挂着 Turnstile

```bash
H='https://<sub2api-host>'
curl -sk --noproxy '*' "$H/api/v1/settings/public" | jq '{turnstile_enabled, linuxdo_enabled, github_enabled}'
# 期望：turnstile_enabled=true，且对应 provider 为 true

curl -sk --noproxy '*' -X POST "$H/api/v1/auth/login" \
  -H 'Content-Type: application/json' \
  -d '{"email":"probe@example.com","password":"x"}'
# 期望：{"code":"TURNSTILE_VERIFICATION_FAILED", ...}（或等价错误码）
```

判据：登录口缺 Turnstile token 被拒 ⇒ 闸门对 `/auth/login` 生效。**这一步是整条结论的对照前提，不能跳。**

### S1 主判据：OAuth start 无 token 也能 302

```bash
for P in github linuxdo; do
  echo "== $P =="
  curl -sk --noproxy '*' -D - -o /dev/null -c "jar_$P.txt" \
    "$H/api/v1/auth/oauth/$P/start"
done
```

命中形态（本例）：

```
HTTP/2 302
location: https://github.com/login/oauth/authorize?client_id=...&redirect_uri=...&state=<opaque>&scope=...
set-cookie: email_oauth_state=<...>; Path=/; HttpOnly; SameSite=Lax
set-cookie: oauth_pending_browser_session=<...>; Path=/; HttpOnly; SameSite=Lax
```

判据（三条同时成立）：

1. 无任何 Turnstile token / 无 Cookie 起步，仍返回 `302`；
2. `Location` 指向真实 provider 授权页，且 `state` 为非空不透明串；
3. 响应里下发 `email_oauth_state` 与 `oauth_pending_browser_session` 两个 Cookie。

对比：同一实例 `/api/v1/auth/login` 无 token → 直接 4xx `TURNSTILE_VERIFICATION_FAILED`。**两条路由的策略不一致就是本条的全部内容。**

### S2 边界确认（必做，否则会误判成绕过）

```bash
# a) state 是否真校验：用别的会话的 state 打回调
curl -sk --noproxy '*' -D - -o /dev/null -b jar_github.txt \
  "$H/api/v1/auth/oauth/github/callback?code=zzz_probe&state=forged_state"
# 期望：400/302 带 error=invalid_state（严格校验）

# b) redirect_uri 是否可改
curl -sk --noproxy '*' -D - -o /dev/null \
  "$H/api/v1/auth/oauth/github/start?redirect_uri=https://evil.example/cb"
# 期望：Location 里的 redirect_uri 仍为服务端固定值（不受参数影响）

# c) 有没有拿到会话
curl -sk --noproxy '*' -b jar_github.txt "$H/api/v1/admin/dashboard" -o /dev/null -w '%{http_code}\n'
# 期望：401 UNAUTHORIZED（未取得 JWT）
```

判据：三条都是「防守方正确」的形态 ⇒ 只能按 coverage gap 定级 low。任一条反向（state 不校验 / redirect_uri 可控 / start 直接下发会话）才升级。

## 4. 影响与边界（照抄，别夸大）

- **成立**：OAuth 起点端点未纳入 Turnstile 闸门，匿名可无限次触发 302 与两次 Cookie 下发；人机校验策略在认证面上不一致，属于可被脚本化批量触发的入口（对上游 provider 的授权页形成间接压力，也可用于批量生成 `oauth_pending_browser_session`）。
- **不成立**：未取得 JWT / 未建立会话 / 未绕过任何身份校验；`state` 严格校验、`redirect_uri` 服务端固定、admin 路由 401。**不要写成「Turnstile 可绕过登录」。**
- 未测试速率限制；如需批量验证先确认是否 429，避免把限流当成「无防护」。
- 未验证 linuxdo provider 的回调链；只证 start 端点行为。

## 5. 失败时的常见原因

| 现象 | 原因 / 处置 |
|---|---|
| `/api/v1/settings/public` 404 | 不是 Sub2API，或版本 < 0.2.x；换指纹（`/api/v1/setup`、前端 bundle 里的 sub2api 字样） |
| `turnstile_enabled:false` | 该实例本就没开人机校验；本条不成立（没有可对比的闸门） |
| start 返回 401/403 | 该版本给 start 也加了会话要求；本条不成立 |
| start 返回 302 但 Location 是本站 `/login` | provider 未启用（`github_enabled=false`）；换启用的 provider |
| 回调 `invalid_state` | 正常（说明校验严格）；不是失败 |
| 000 / TLS EOF | 走了代理；`--noproxy '*'` 重试，必要时 `--resolve` 钉源站 |
| 302 但无 `email_oauth_state` | 版本差异（Cookie 名不同）；用 `-D -` 看实际 `set-cookie` 全量 |

## 6. 处置建议

- 把 Turnstile（或等价的频控）挂到 `/api/v1/auth/oauth/*/start`，与 `/auth/login` 保持一致。
- 至少对 start 端点按 IP 做速率限制，并对 `oauth_pending_browser_session` 设置短 TTL 与单会话单次消费。