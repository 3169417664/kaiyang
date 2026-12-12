# CORS 白名单后缀通配 + Allow-Credentials:true —— 从「配置缺陷」升级为「受信 Origin 被第三方控制」

## 前置条件
- 目标 API 前缀（本例 `/ws/*`）匿名可达，无需账号。
- `curl -sk --noproxy '*'` 直连：平台 mitm 代理会改写/丢弃 `Origin`，是这类判定最常见的假阴性来源。
- 只读探测：GET + OPTIONS，不触发写操作。

## 一、三条 curl 定性（缺一不可）

### 1) 受信 Origin 被反射（基线）
```http
GET /ws/user/location HTTP/1.1
Host: &lt;主域&gt;
Origin: https://&lt;任意子域&gt;.&lt;主域&gt;
```
```http
HTTP/1.1 200 OK
access-control-allow-origin: https://&lt;任意子域&gt;.&lt;主域&gt;
access-control-allow-credentials: true
vary: Origin, Accept-Encoding
access-control-expose-headers: X-RateLimit-Remaining, X-RateLimit-Reset
```

### 2) 预检放行写方法与 Authorization（危害面）
```http
OPTIONS /ws/vault/withdraw HTTP/1.1
Host: &lt;主域&gt;
Origin: https://&lt;任意子域&gt;.&lt;主域&gt;
Access-Control-Request-Method: POST
Access-Control-Request-Headers: authorization,content-type
```
```http
HTTP/1.1 204 No Content
access-control-max-age: 86400
access-control-allow-origin: https://&lt;任意子域&gt;.&lt;主域&gt;
access-control-allow-credentials: true
access-control-allow-methods: GET,POST,PUT,DELETE,HEAD,OPTIONS
access-control-allow-headers: authorization,content-type
```
→ 浏览器侧允许带 Bearer 跨源调用写接口（提现/充值/打赏等）。

### 3) 证明是「后缀通配」而不是「显式枚举」
```http
GET /ws/user/location HTTP/1.1
Host: &lt;主域&gt;
Origin: https://nonexist-zz91.&lt;主域&gt;      # 该子域 DNS 根本不存在
```
→ 仍 200 + ACAO 逐字回显 + ACAC:true。
**判据：连不存在的子域都被信任 ⇒ 白名单未做资产存在性/归属校验，任何可被接管的子域都是受信 Origin。**

## 二、必须做的阴性对照（防止把「无差别反射」误判成「白名单通配」）
以下 Origin 均应**没有** `access-control-allow-origin`：
- `https://evil-attacker.example`
- `https://&lt;主域&gt;.evil-attacker.example`（后缀伪装）
- `https://not&lt;主域&gt;`（无点分隔）
- `null`
- `http://&lt;子域&gt;.&lt;主域&gt;`（仅 https 生效的常见实现）

若上面任一条也被反射，结论应改写为「任意 Origin 反射」——危害更大但根因不同。

## 三、与子域接管串联（价值放大）
1. 用子域枚举 + NS 委派检查找出「父区单独 NS 委派、zone 已被第三方认领」的子域；
2. 访问该子域取首页/证书，确认实际托管方与内容可控（本例 `server: Surge` + 自签证明页 + Let's Encrypt 公信证书）；
3. 在受信子域上部署页面，浏览器即认为该页面可对 `/ws/*` 做带凭据跨源读写。

## 四、影响边界（不要夸大）
- **成立**：受信子域上的任意页面可跨源调用 `/ws/*` 并**读取响应体**；预检允许写方法与 `authorization` 头。
- **不成立（本轮实测）**：登录态若存 `localStorage`（本例键 `auth`），CORS 无法直接读取他人 Bearer；`Set-Cookie` 仅 `__cf_bm` 且 `HttpOnly`。落地仍需用户交互（受信域钓鱼页诱导重新登录、或骗取 OAuth 回调）。
- **未验证**：OAuth `redirect_uri` 是否接受该子域（入口被 Cloudflare challenge 拦），不能写成已接管。

## 五、证伪条件
1. 用不存在子域 Origin 复测无 ACAO ⇒ 不是后缀通配，只是有限白名单；
2. 非后缀 Origin 同样被反射 ⇒ 属「任意 Origin 反射」，应另立条目；
3. `access-control-allow-credentials` 缺失 ⇒ 无法带凭据，只能读公开数据。

## 六、修复方向
- 白名单改为显式枚举并做「资产是否仍归本方所有」的校验（CNAME/A 记录指向自有）；
- 移除 `Access-Control-Allow-Credentials: true`，改用 token 绑定的同源代理；
- 对被委派出去的子域做周期性接管审计。

## 证据锚点
2026-11-12 20:51–21:32 UTC，ARTEX 执行机 Linux bash，`curl 8.x --noproxy '*'` / `dig 9.20` / `openssl s_client`；无 traffic_refs（全程直连未经流量采集代理）。