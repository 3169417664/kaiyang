# BitradeX launchpad 服务 OpenAPI 文档未授权暴露

## 结论

`GET /v1/launchpad/v3/api-docs`（app.bitradex.mobi，同网关 app.bitradex.ai / www.bitradex.ai）
**不带任何 Authorization / Cookie / token**，仅带 App 客户端头即返回 HTTP 200 与 30325 字节全量 OpenAPI 文档。
同网关 `user`、`spot-wallet` 等服务的同名路径无 token 时返回 401，证明是 launchpad 单个服务的安全配置遗漏，而非网关全局放行。

## 前置条件

1. 目标 App 网关可达（Cloudflare 前置，直连 origin 走公网 HTTPS）。
2. **必须**带 App 客户端头，缺任一个即 500/403：
   - `check_agent: app_traffic`
   - `device: app`
   - `lang: en`
3. `client-ip: <允许地区的公网IP>`（自填，用于过地区判定）、iPhone UA（桌面 UA 易被 Cloudflare 456 拦）。
4. 执行机有系统/记录代理时**必须绕开**（`curl --noproxy '*'`、python `trust_env=False` / `ProxyHandler({})`），
   否则回包被中间层改写，出现 502/空体假阴性。
5. 不需要账号、token、Cookie、验证码。

## 请求

```http
GET /v1/launchpad/v3/api-docs HTTP/1.1
Host: app.bitradex.mobi
check_agent: app_traffic
device: app
lang: en
client-ip: 203.0.113.77
User-Agent: Mozilla/5.0 (iPhone; CPU iPhone OS 17_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Mobile/15E148
Accept: application/json
```

```bash
curl.exe -sS -k --noproxy "*" -D launchpad_headers.txt -o launchpad_notoken.json \
  -w "status=%{http_code} len=%{size_download}\n" \
  "https://app.bitradex.mobi/v1/launchpad/v3/api-docs" \
  -H "check_agent: app_traffic" -H "device: app" -H "lang: en" \
  -H "client-ip: 203.0.113.77" \
  -H "User-Agent: Mozilla/5.0 (iPhone; CPU iPhone OS 17_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Mobile/15E148"
```

## 响应

```
HTTP/1.1 200 OK
Content-Type: application/json
Server: cloudflare      # len=30325

{"components":{"schemas":{"SubscribeReq":{"description":"申购请求参数",
  "required":["amount","currencyId","projectId","userId"] ...}} ...
```

共 13 条路由，含两个写口定义：
- `/private/launchpad/subscribe` —— 申购（SubscribeReq: userId / projectId / amount / currencyId）
- `/private/launchpad/invite/bind` —— 邀请绑定

`userId` 出现在写口请求体的 required 字段里，是后续测「能否用自己的 token 替他人 userId 下单/绑定」的直接线索。

## 阴性对照（判定「单服务遗漏」的关键）

| 路径 | 无 token 响应 |
|---|---|
| `/v1/launchpad/v3/api-docs` | **200**，30KB 全量文档 |
| `/v1/user/v3/api-docs` | 200 包体 `{"code":401,"msg":"Login expired, please retry","msgInfo":{"template":"Token expire."}}` |
| `/v1/spot/wallet/v3/api-docs` | 401 Unauthorized（空体） |

同一网关、同一套 App 头，只有 launchpad 放行 ⇒ 配置遗漏（springdoc 路径未加入鉴权白名单/未挂 filter）。

## 判据

1. **成立**：HTTP 200 + `Content-Type: application/json` + body 含 `"openapi":"3.x"` 或 `"components":{"schemas"`，且
   不用任何认证凭证。
2. **定性**：至少再打 2 个同网关兄弟服务的同名路径，均为 401/401-JSON，才能下「单服务遗漏」结论；
   若全站服务都 200，则应升级为网关全量裸奔（另立条目，危害等级更高）。
3. **危害边界**：文档本身只是契约泄露，不直接等于可利用。文档里的 `/private/*` 写口必须单独做无损验证
   （用不存在 id / 超小额度 / 幂等参数），**未验证前不得宣称「未授权可申购」**。

## 复用价值

- 拿到 13 条路由 + 全部 schema 的字段名/类型/必填/枚举，可直接驱动越权（userId 替换）、参数注入、
  隐藏参数补全三类测试，比盲猜参数省大量请求。
- 该文档同时暴露服务边界（哪些接口属 launchpad），可与 `/actuator/health` 泄露的微服务清单交叉，
  补齐路由前缀。

## 已排除的失败原因

- 缺 `check_agent` / `device` / `lang` → 500 或 403；
- 走本机代理 → 502 / 空体（假阴性），非目标真实行为；
- 服务名拼错 → 404（网关无该路由），不是被鉴权拦；
- 带过期 token 去打 → 401，容易被误判为「需登录」，验证时务必**先不带** Authorization。