# 跨 vhost Keycloak 存在性差分判定（并纠正资产误登记）

## 0. 这条解决什么问题

同一父域下常见多 host 部署：一个 host 跑 Keycloak（`client.`），另一个跑运营后台 SPA（`admin.`）。
扫描器/人工探测在 `admin` 上请求 `/auth/realms/<realm>/.well-known/openid-configuration` 拿到 **200**，
很容易写成「admin 上也有一套 Keycloak / 同一实例可达」，甚至登记成资产。

真相往往相反：`admin` 由 openresty 直出静态 SPA，任何不存在的路径都回 `index.html`（catch-all），
`/auth/*` 根本没有反代上游。**200 是兜底页，不是 Keycloak。**

本文给出可复现的判别流程：一次跑 6 条探针 + 1 条根锚点，与兄弟 host 做同路径对照，
用「逐字节同体」而不是状态码来定论；并说明为什么这类「白名单放行」通常收益为零。

## 1. 前置条件

- 零账号、零 Cookie、零 Authorization、不提交任何表单。
- 能出网访问 443/tcp。
- 同一父域下已有一个**确认**托管 Keycloak 的 host 作对照基线（`IDP_HOST`）。
  若没有对照，也可只靠「探针全等于 GET /」判定，但定性强度弱一档。
- **通道**：python3 requests `Session.trust_env=False`（等价 `curl --noproxy '*'`），
  `verify=False`，`allow_redirects=False`。走平台/本机 mitm 代理会改写 Location、压缩响应体，
  是这类判定最常见的假阴性来源。
- 串行 `sleep 1.6s`，固定 UA，全部只读 GET。

## 2. 探针集（对疑似 host `BO_HOST`，6 条 + 1 条锚点）

| # | 路径 | 若真有 Keycloak 的期望 |
|---|------|------------------------|
| 1 | `/auth/realms/<REALM>/.well-known/openid-configuration` | 200 + `application/json` + issuer/authorization_endpoint/token_endpoint |
| 2 | `/auth/realms/master/.well-known/openid-configuration` | 200 + JSON（master realm 一般也在） |
| 3 | `/auth/realms/zzqNoSuchRealm` | **404** + `{"error":"Realm does not exist"}` |
| 4 | `/auth/realms/<REALM>/protocol/openid-connect/auth?client_id=<CID>&response_type=code&scope=openid&redirect_uri=https%3A%2F%2Fevil.example%2Fcb` | 400 + Keycloak 登录页（`Invalid parameter: redirect_uri`） |
| 5 | 同上，换 `client_id=security-admin-console` + `prompt=none` + `state=...` + 自生成 S256 PKCE + `redirect_uri` 指向 `BO_HOST` 的 console 路径族 | 302（放行）或 400（不放行），二者都必须带 Keycloak 语义 |
| 6 | `/auth/realms/<REALM>/account/` | 200 + `Keycloak Account Management` 主题页（数万字节） |
| 7 | `/`（锚点） | 记录 status/size/md5，作为「SPA 兜底体」的基准 |

## 3. 判据（三条，缺一条就别下结论）

**判据 A —— 真的有 Keycloak**：任一探针返回 `application/json` 且含 `issuer` / `authorization_endpoint` / `token_endpoint`；
或不存在 realm 返回 404 + `Realm does not exist`；或出现 `Set-Cookie: AUTH_SESSION_ID/KC_RESTART`、`KC_RESTART`、`kcContext`。

**判据 B —— 根本没有 Keycloak 上游（catch-all）**：6 条探针与探针 7 的响应**逐字节同体** ——
同 status、同 `Content-Length`、同 md5，`Content-Type: text/html`，
零 `Set-Cookie`，无 realm 语义、无 `kcContext`、无 Keycloak 安全头（`Referrer-Policy` / `X-Frame-Options` / `X-Content-Type-Options` 全无）。
脚本里直接做 `d == b` 比对，不要肉眼看状态码。

**判据 C —— 跨 host 差分**：同一路径在 `IDP_HOST` 与 `BO_HOST` 上形态完全不同
（例：一个 200/6189B/53 键 JSON、一个 501B HTML 0 键；一个 404/32B、一个 200 SPA）。
DIFF 成立 ⇒ catch-all 定性成立，此前登记的「该 host 上 Keycloak 可达」资产应回滚。

## 4. 判定后的可利用性推理（为什么白名单放行也等于零）

即使 `userToBackoffice` 之类 client 的 redirect_uri 白名单**确实放行** `BO_HOST` 的 console 路径族
（表现为 `prompt=none` 拿到 302 → `Location: <BO_HOST>/...?error=login_required&state=...`，
而不是 `unauthorized_client` / `invalid_request`），也不等于存在劫码面：

1. **发送侧成立**：`response_type=code` + PKCE 被接受，redirect_uri 在白名单内 —— 这一步只能证明「能跳过去」。
2. **执行点不成立**：`BO_HOST` 不托管 Keycloak ⇒ 该源上不存在 Keycloak 主题里的模板 sink
   （如 keycloakify 注册主题的 `OZ()` / `value='${r[i]}'` innerHTML 拼接）。
3. **消费点不成立**：`BO_HOST` 的 console 路径只是 SPA `index.html`（React Router 6），
   没有 Keycloak console 页面，没有 code/state 消费逻辑；且回投的 Location 属跨源，
   `IDP_HOST` 源内的 JS 读不到 `BO_HOST` 源 URL。

结论：这类跨 vhost 变体在**执行点与消费点两端同时不成立**，必须放弃，
把精力留在真正托管 Keycloak 的源内闭环。

## 5. 失败时的常见原因（按出现频率排序）

1. **只看状态码**：200 就当成 Keycloak 可达 —— 本条找出的资产误登记就是这么来的。必须比对 size + md5 + Content-Type + Set-Cookie。
2. **跟随 302**：`allow_redirects=True` 会把 `login_required` 与 `invalid redirect_uri` 的差别抹平，看不到 Location。
3. **走代理**：Location / 响应体被改写或压缩，`--noproxy '*'` 的星号若不加引号还会被 shell 展开。
4. **只测一条不存在的 realm**：打在没有 `/auth` 上游的 host 上恒 200，无法区分「realm 不存在」和「没有 Keycloak」；必须有根锚点做同体比对。
5. **把 redirect_uri 白名单放行直接写成漏洞**：先问「落点有没有消费端」，否则只是 302 玩具。
6. **忽略同父域不同 host 可能落在同一 ingress**：先做 TLS 证书层判据（未登记 SNI 会返回 Kubernetes Ingress 默认假证书），能省掉一半应用层探针。

## 6. 证伪条件（满足任一条即推翻本条结论）

- a) `BO_HOST` 任一 `/auth/*` 返回非兜底体：出现 JSON discovery、Keycloak 错误页、`Set-Cookie`、或 size/md5 与 `GET /` 不同。
- b) 白名单 client 对 `BO_HOST` console 路径返回 400 `Invalid parameter: redirect_uri` 以外的语义错误，或出现 Keycloak 会话 Cookie。
- c) `BO_HOST` 的 SPA 里出现消费 `code` / `state` 的脚本路径（说明有真实回调处理逻辑）。

## 7. 实例锚点（可作对照样本）

- `BO_HOST` = `admin.<domain>`：6 条 `/auth/*` 探针 + `GET /` 全部 **200 / 501B / md5=4483175f53507e2a5f6cc16cc44d0f20**，
  body 为 `<!doctype html>…<title>…BackOffice</title>…<base href="/">…<div id="root"></div>`；
  响应头 `Content-Type: text/html`、`ETag: W/"6af2e594-1f5"`、`Access-Control-Allow-Origin: *` + `Access-Control-Allow-Credentials: true`，无 `Set-Cookie` → openresty 静态层。
- `IDP_HOST` 同批：well-known **200 / 6189B / 53 键**（issuer `https://client.<domain>/auth/realms/<REALM>`）、
  master **200 / 6085B / 53 键**、不存在 realm **404 / 32B** `{"error":"Realm does not exist"}`、
  account **200 / 42039B** `Keycloak Account Management`。
- 白名单：`userToBackoffice` → **302 / 0B** `Location: <BO_HOST>/auth/admin/<REALM>/console/?error=login_required&state=zzq...` + `AUTH_SESSION_ID`；
  `security-admin-console` 同 redirect_uri → **400 / 1917B** `Invalid parameter: redirect_uri`（两 client 白名单相互独立）。
- 离线旁证（零发包）：`BO_HOST` 的 SPA 运行时配置 `auth.url` 指向 `IDP_HOST` 域 → 与「本机不托管 Keycloak」自洽。

## 8. 与既有条目的关系

- **admin 接收侧不消费 OIDC code/state**（negative）：那条证明「消费端不存在」；本条证明「上游也不存在」。两条可叠加，先跑本条（更便宜），再跑消费端审计。
- **Keycloak `/auth/realms/%2e%2e/admin/*` 穿越三步差分法**：确认「确有 Keycloak」之后才轮得到该条；本条判 B 成立时直接跳过。
- **ingress-nginx 未登记 vhost 假阳性指纹**：TLS 层的最前置筛子（未登记 SNI 返回 `Kubernetes Ingress Controller Fake Certificate`），建议先做，再进应用层探针。