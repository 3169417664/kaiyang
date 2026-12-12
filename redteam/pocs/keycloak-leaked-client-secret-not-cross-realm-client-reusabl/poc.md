# 已证否：Keycloak 泄露 client_secret 不跨 client / 跨 realm 复用

## 结论

Keycloak 的 confidential client 凭据（`client_id` + `client_secret`）是**按 client 绑定**的。从 A 处
（前端 bundle、另一个 realm、另一套环境）捞到的一组**确实有效**的 secret，不能用来：

- 以另一个 `client_id` 调 `grant_type=client_credentials`；
- 或兑换另一个 client 在 authorize 阶段泄露出来的授权码（`grant_type=authorization_code`）。

两种情况 token 端点都回：

```
HTTP/1.1 401
{"error":"unauthorized_client","error_description":"Invalid client or Invalid client credentials"}   # 约 98 字节
```

这个回显与「secret 真的写错 / client 不存在」**完全相同**，因此无法用回显区分「凭据无效」和「凭据对但
不属于这个 client」——不要据此推翻前面的开放重定向结论。

## 实测记录（去标识化）

```
POST /auth/realms/sisbr/protocol/openid-connect/token
Host: <IDP>
Content-Type: application/x-www-form-urlencoded

grant_type=client_credentials&client_id=sicoob-consorcio&client_secret=<REDACTED>
→ 401  98B  {"error":"unauthorized_client","error_description":"Invalid client or Invalid client credentials"}
```

三组来自门户前端的 confidential 凭据（`portal_developer_web` / `TOKEN_API` / `APIC`）逐个试，三次全 401。
而同一批 secret 在**另一个 realm（externo）** 用其对应 client_id 能正常签发 token（见条目
`keycloak-externo-frontend-hardcoded-client-creds-client-cred`）——证明凭据有效，只是不通用。

同 realm 的 public client（`account-console`）用同一外域 `redirect_uri` → HTTP 400
「Parâmetro inválido: redirect_uri」，说明 public client 的 redirect 是白名单锁死的，
**不存在「public client + 通配 redirect」的组合**可用来绕过 secret 要求。

## 判据表

| 现象 | 判定 |
|---|---|
| token 端点 401 `unauthorized_client` / 98B | confidential client（需要 secret），或 secret 不属于该 client |
| token 端点 400 `invalid_grant` | public client 或 PKCE 未强制 → 通配 redirect 可直接升级 high |
| 401 `invalid_client` | client_id 不存在 / 未开该 grant |
| 换 client_id 后仍 401，但原 realm 能用 | 典型「secret 不跨 client」，停止尝试 |

## 为什么值得记

发现通配 `redirect_uri` 时最容易犯的错，就是拿现场顺来的任意 secret 去尝试兑换授权码，然后因为 401
误判"这个洞不成立"。正确的定级逻辑只看**该通配 client 本身**是不是 public / 是否强制 PKCE；
手上的 secret 属于哪个 client 是另一回事。定级结论：confidential + 通配 redirect = open redirect +
code 投递前置 = medium；public + 通配 redirect = 账号接管 = high。