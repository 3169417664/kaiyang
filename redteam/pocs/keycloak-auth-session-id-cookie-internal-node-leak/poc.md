# Keycloak AUTH_SESSION_ID Cookie 泄露内部认证集群节点名

## 0. 一句话
Keycloak 在配置了集群 node/hostname 标识时，会把**节点名 + 部署序号**拼进 `AUTH_SESSION_ID` 的第三段。该 Cookie 对**匿名 authorize 请求**也照发，于是任何未认证访问者一次 GET 就从响应头读到内部认证服务主机名、环境名与内部根域。

## 1. 前置
- 无需账号 / Cookie / Token。
- 能访问目标 Keycloak（公网经 CDN 也可）。
- `curl -sk --noproxy '*'`（走本机/平台代理会改写响应头 = 假阴性）。

## 2. 最小复现（一发定生死）
```bash
curl -sk --noproxy '*' -D h.txt -o body.html \
  "https://<KEYCLOAK_HOST>/realms/master/protocol/openid-connect/auth?client_id=security-admin-console&response_type=code&scope=openid&redirect_uri=https%3A%2F%2F<KEYCLOAK_HOST>%2Fadmin%2Fmaster%2Fconsole%2F&code_challenge=<S256_CHALLENGE>&code_challenge_method=S256&state=x"
grep -i '^set-cookie' h.txt
```
命中（关键在 Cookie 值第三段）：
```
set-cookie: AUTH_SESSION_ID=<b64>.<n>.<service>.<project>.prod2.<internal-root>-60720;Version=1;Path=/realms/master/;Secure;HttpOnly;SameSite=None
```
即：**内部认证服务名 `<service>` + 项目名 `<project>` + 环境 `prod2` + 内部根域 `<internal-root>`（本例由 pananames 托管）+ 部署序号 60720**。
同一实例换第二个 realm（`/realms/multitenant/...`，client_id 换成业务 client）→ 200 且 cookie 同形态，排除单次偶发；两 realm 均下发自定义俄语登录主题，说明是多租户正式环境。

## 3. 定性：确认这是「内部命名空间」而不是公网别名
```bash
dig +short A     <service>.<project>.prod2.<internal-root> @8.8.8.8   # 空
dig +short AAAA  <service>.<project>.prod2.<internal-root> @8.8.8.8   # 空
dig +short CNAME <service>.<project>.prod2.<internal-root> @8.8.8.8   # 空
dig +short NS    <internal-root> @8.8.8.8                             # ns1~ns4.pananames.com.
dig +short SOA   <internal-root> @8.8.8.8
dig +short A     zz-nosuch-<rand>.<project>.prod2.<internal-root> @8.8.8.8  # 空（无泛解析对照）
```
判据：A/AAAA/CNAME 全空 + 通配对照空 ⇒ 该名字只在内网解析，泄露的是真实内部拓扑而非公网别名。
可据此反推其内部命名规范：`<service>.<project>.prod{N}.<internal-root>`，对横向/资产归属有价值。

## 4. 顺带常测的两项（不是本条主证据）
- `GET /admin/master/console/` 在**同一个 vhost 的裸源站 IP** 上也返回 Keycloak 管理控制台（`--resolve <KEYCLOAK_HOST>:443:<ORIGIN_IP>`），说明该认证根可绕开 CDN 的 WAF/限速/地区封禁 → 与「源站未做回源白名单」联动。
- 双 realm（master / multitenant）与两个 client（security-admin-console / 业务 global-admin）的存在性可据此确认。

## 5. 判据与证伪
- 命中：`Set-Cookie: AUTH_SESSION_ID` 值中出现 `.1.<hostname>-<deployId>` 形态，且 `<hostname>` 公网不可解析。
- 证伪 ①：cookie 值只是一串 UUID、无 hostname 后缀 → 该实例关掉了 node 标识，本条不成立。
- 证伪 ②：该主机名公网能解析出 A/AAAA → 「内部命名空间」定性错误。
- 证伪 ③：`--resolve` 裸源站 IP 的 `/admin/master/console/` 非 200 / 非 Keycloak 页 → 源站直达结论不成立。

## 6. 常见失败原因
| 现象 | 原因 |
|---|---|
| 400 / 直接错误页且无 Set-Cookie | 缺 `response_type=code`、`scope=openid` 或 `redirect_uri` 不在 client 白名单 |
| 只拿到 `KC_RESTART` 或空 cookie | client_id 不存在 / realm 名写错 |
| 走 CDN 时 cookie 被剥 | 用了 `-D` 但没 `-o`，把 body 和 header 混在一起；或代理改写了 header |
| 同一 realm 多次结果不同 | 多副本轮转，属正常；用同一发对比形态即可，不要比对具体节点名 |

## 7. 影响与定级
已证实：匿名一次 GET 即读到内部认证服务主机名、环境名、内部根域、DNS 供应商、部署序号，以及双 realm / 双 client 的存在性。
未证明：该主机名公网不可达，无法直接访问；本轮未取得任何 token 或管理会话（token 端点 client 矩阵 global-admin=invalid_grant / account=unauthorized_client / eco=invalid_client，DCR 403，registrations 400，18 条 broker descriptor 全 404）。
故定 low：基础设施命名与内部拓扑泄露，属于后续内网横向的命名规范输入，不是身份获取。
修复：Keycloak 关闭 node/hostname 拼接（或改为不透明 UUID），并对公网入口剔除该 Cookie 的节点后缀。