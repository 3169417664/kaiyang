# Keycloak /auth/* CORS 反射任意 Origin + 允许携带凭据

## 一、前置条件

- 目标以 Keycloak 的 legacy `/auth` 前缀对外提供（`https://<host>/auth/realms/<realm>` 可匿名访问）。
  新版默认是 `/realms`，但可通过 `http-relative-path` 配成 `/auth`，所以路径本身只能当线索、不能当版本结论。
- 零凭据：不需要账号、Cookie、Authorization、token。realm 元数据端点本身是公开的。
- **必须 `curl --noproxy '*'` 直连**。本机 mitmproxy / 平台流量代理会改写甚至丢弃 `Origin` 请求头，
  是这类测试最常见的假阴性来源（也见过代理侧自己加 CORS 头造成假阳性）。
- 只发 GET / OPTIONS，全部只读，不触发任何状态变更。

## 二、复现步骤

设 `H=<target-host>`（承载 Keycloak 的 vhost）。

### 0) 确认对象确实是 Keycloak

```bash
curl -sk --noproxy '*' -D - "https://$H/auth/realms/master" | head -30
```

期望：`HTTP/2 200`、`content-type: application/json`，正文形如

```json
{"realm":"master","public_key":"MIIBIjANBgkqhkiG9w0BAQEFAAOCAQ8A...","token-service":"...","account-service":"..."}
```

有 `realm` / `public_key` / `token-service` 三件套即可确认是 Keycloak 而非别的 JSON 网关。

### 1) 主判据：任意 Origin 被原样反射，且同时允许凭据

```bash
curl -sk --noproxy '*' -H 'Origin: https://a.example' -D - -o /dev/null \
  "https://$H/auth/realms/master"
```

判定成立需要**两个头同时出现**：

```http
access-control-allow-origin: https://a.example     ← 逐字回显请求里的 Origin（不是 *）
access-control-allow-credentials: true
```

说明：
- 只反射 Origin 但 **没有** `allow-credentials: true` → 只能做匿名跨源读，价值大幅下降；
- 只给 `ACAO: *` 且 **同时** `ACAC: true` → 浏览器会直接拒绝，属**非法组合**，不可利用（见阴性对照）；
- 必须是"逐字回显"，这才是反射型实现缺陷的直接证据。

### 2) null 源（沙箱 iframe / file:// / data: 页面）

```bash
curl -sk --noproxy '*' -H 'Origin: null' -D - -o /dev/null "https://$H/auth/realms/master"
```

期望 `access-control-allow-origin: null` + `access-control-allow-credentials: true`。
这一条价值最高：它意味着攻击者不需要任何自有域名（不用注册域名、不受白名单后缀限制），
一个 `<iframe sandbox srcdoc=...>` 或本地 `file://` 页面就能发起带凭据的跨源请求。

### 3) 本地源 / 非 HTTP 源

```bash
curl -sk --noproxy '*' -H 'Origin: http://127.0.0.1:9' -D - -o /dev/null "https://$H/auth/realms/master"
```

同样逐字回显 = 白名单判断逻辑整体缺失（不是"漏了某几个域"，而是"根本不做匹配"）。

### 4) OPTIONS 预检：确认浏览器侧不会拦截实际请求

```bash
curl -sk --noproxy '*' -X OPTIONS \
  -H 'Origin: https://evil.example' \
  -H 'Access-Control-Request-Method: GET' \
  -D - -o /dev/null "https://$H/auth/realms/master"
```

期望 200 + 

```http
access-control-allow-origin: https://evil.example
access-control-allow-credentials: true
access-control-allow-methods: GET, HEAD, OPTIONS
access-control-allow-headers: Origin, Accept, X-Requested-With, Content-Type, Access-Control-Request-Method, Access-Control-Request-Headers, Authorization
access-control-max-age: 3600
```

`allow-headers` 里出现 `Authorization` 是关键——意味着跨源不仅能发 GET，还能带 Bearer/自定义会话头。
预检不通过（403/无 ACAO）时浏览器会阻断后续实际请求，此时整条链只能在非浏览器客户端复现（价值归零）。

### 5) 把结论推到"带身份语义"的端点上

```bash
curl -sk --noproxy '*' -H 'Origin: https://evil.example' -D - -o /dev/null \
  "https://$H/auth/realms/master/protocol/openid-connect/userinfo"
curl -sk --noproxy '*' -H 'Origin: https://evil.example' -D - -o /dev/null \
  "https://$H/auth/realms/<other-realm>/protocol/openid-connect/userinfo"
```

本次实测：两处都返回 `401`，但**依然带** `access-control-allow-origin` 回显 + `ACAC: true`。
即"跨源读取的通道已开好，缺的是凭据载体"（无 token → 401，业务数据读不到）。
这一步决定了定级：只有通道没有数据 → 配置缺陷（medium）；能读到他人数据 → 升级。

### 6) 阴性对照（不可省，否则结论站不住）

```bash
# a) 换一个完全不同的 Origin，确认是逐字跟随而不是固定/缓存值
for o in https://b.example https://c.example:8443 http://d.example; do
  curl -sk --noproxy '*' -H "Origin: $o" -D - -o /dev/null "https://$H/auth/realms/master" \
    | grep -i '^access-control-allow-origin'
done

# b) 打一条非 /auth 的路径，看是不是全站同一份静态 CORS 头
curl -sk --noproxy '*' -H 'Origin: https://a.example' -D - -o /dev/null "https://$H/zzq-cors-test"

# c) 打一条必然不存在的 /auth 子路径，区分"全局兜底"与"/auth 路由级覆盖"
curl -sk --noproxy '*' -H 'Origin: https://a.example' -D - -o /dev/null \
  "https://$H/auth/realms/master/zzq-nonexistent-9x7q"
```

本次实测的对照结果：非 `/auth` 路径 `/zzq-cors-test` 回的是 `access-control-allow-origin: *` + `access-control-allow-credentials: true`
（浏览器拒绝的非法组合），与 `/auth/*` 上的"逐字反射 + 允许凭据"**不是同一份头**——
说明这是 Keycloak 侧（或其 /auth 路由段）独立覆盖出来的行为，而不是边缘网关/ingress 的统一兜底。
没有这一步，很容易把"网关统一 CORS 头"误报成"Keycloak 配置缺陷"。

## 三、判据速查

| 观测 | 结论 |
|---|---|
| ACAO 逐字回显 + ACAC:true + OPTIONS 200 | 凭据型跨源读取通道成立 |
| ACAO 逐字回显，无 ACAC | 仅匿名跨源读，价值低 |
| ACAO: `*` + ACAC:true | 浏览器拒绝，**不可利用**（常见误报） |
| ACAO 固定为某个业务域，换 Origin 不变 | 白名单生效，非缺陷 |
| /auth 与 非 /auth 路径头一致 | 网关统一配置，归因需谨慎 |
| userinfo 无 token 恒 401 | 缺凭据载体，按配置缺陷定级，不上调 |

## 四、常见失败/误判原因

1. **走代理**：`Origin` 被改写或丢弃 → ACAO 缺失/回显成代理域。一律 `--noproxy '*'`，并逐 IP/逐 ingress 复测。
2. **只测 GET 不测 OPTIONS**：预检可能由不同 handler 处理，GET 反射不代表预检放行（反之亦然）。
3. **把 `ACAO:*` + `ACAC:true` 当可利用**：这是浏览器规范明确拒绝的非法组合，报出去会被打回。
4. **路径打错**：新版 Keycloak 默认 `/realms/<realm>`，`/auth/realms/<realm>` 只是由于 `http-relative-path` 配置；
   两条路径的头可能来自不同层（网关 vs Keycloak），必须分别取基线。
5. **缓存干扰**：边缘缓存会把上一发的 ACAO 带回来。每发都换一个 Origin 值，并带 `Cache-Control: no-cache`。
6. **realm 写错**：不存在的 realm 返回 `404 {"error":"Realm does not exist"}`，仍可能带 CORS 头；
   要用真实存在的 realm（`master` 通常存在）做主判据。
7. **把 401 当成"缺陷不存在"**：401 只是说明该端点需要凭据，CORS 头是否反射要单独看响应头。

## 五、影响与升级路径

- 本缺陷本身 = 同源策略这一层的边界被削弱：任意站点 / null 源都能对 Keycloak 域发起带凭据请求。
- 升级条件（任一即可从 medium 上调）：
  - `/auth` 域下存在**凭 Cookie 会话**即返回敏感数据的端点（account console、admin REST、自定义 protocol mapper 回调等）；
  - 该 Keycloak 同时承担业务站 SSO，且业务侧把身份凭据放在同域 Cookie 上；
  - 能配合 XSS / 子域接管拿到同站上下文，形成"跨源 + 同站"双通道。
- 若目标为纯 API（凭据走 `Authorization` 头而非 Cookie），则跨源读取需要攻击者已持有 token，实际收益有限，应如实降级说明。