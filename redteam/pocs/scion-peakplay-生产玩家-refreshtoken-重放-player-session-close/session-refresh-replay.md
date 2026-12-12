# 结论（negative：缺陷真实存在，但无跨玩家利用面）

目标：`https://api.production.rubyscion.tech`（生产 ALB 44.218.186.57 / 23.20.237.83），必要头 `Site-Domain: play.peakplay.com` + 浏览器 UA。

## 1. 会话结构
- `sessionToken`（Bearer）：HS256，claims = `{userUUID, sessionId, siteId, iat, exp}`，exp-iat = 5h；
- `refreshToken`：外层 HS256，payload = `{sessionToken: <同一内层 JWT>, iat, exp}`，exp-iat = **86400s（1 天）**；仅凭它即可 `POST /player/session/refresh` 换发新 sessionToken。

（此前"30 天"的说法不准确，实测为 1 天滑动续期。）

## 2. 确认的三个缺陷
1. **refreshToken 不轮换、历史 token 不作废**：同一 rt 可无限次重放；每次返回的 refreshToken 会重新签发（字节不同），但 rt0/rt1/rt2 全部继续有效，sessionId 恒定，exp 不断后移 → 每 ≤1 天续一次即可无限期持有会话。
2. **`POST /player/session/close` 不吊销**：body `{sessionToken}` → 200 空体，但之后该 sessionToken 仍可 200 访问 `/player/account`、配套 refreshToken 仍可续签 → 登出是纯客户端动作，服务端无会话状态。
3. **`userType=operator` 不提权**：同一 Firebase token 传 operator 也 200，但只换到另一个 sessionId，claims 无角色/权限，`/player-ops/*` 仍 403。

## 3. 为什么不是跨玩家接管（不要再往升级方向投入）
- 内层 sessionToken 独立强验签（历史已证 alg=none / 弱密钥 / 异密钥 / kid-jku-x5u 注入均被拒），改不了 userUUID；
- refreshToken 外层签名同样无法伪造（篡改内层保留外层签名、用 staging 密钥重签外层均 500 invalid signature）；
- 全平台没有返回他人 refreshToken/sessionToken 的接口；`/player/integration/firebase/resync` 只能删"有 Firebase 账号无玩家记录"的孤儿账号；
- 因此本缺陷只能续签攻击者自建会话，属"凭证泄露后无法用后即废"的防御纵深/合规问题，severity 维持 low。真正的放大器取决于能否先拿到受害者 refreshToken（XSS/日志/本地存储/共享设备），本轮未发现该前置通道。

## 4. 复现步骤（可直接照抄）
### 步骤 0：取公开 Firebase 玩家项目配置
```http
GET /player/session/authconfig?userType=player HTTP/1.1
Host: api.production.rubyscion.tech
Site-Domain: play.peakplay.com
User-Agent: Mozilla/5.0 ... Chrome/124.0
```
返回 200，含 `enabledProviders:["email","google"]` 与 `firebaseConfig{apiKey, authDomain, projectId: scion-firebase-prod-players, ...}`（apiKey 从这里现取，不落库）。

### 步骤 1：自建测试身份并注册玩家（仅自建 @example.com）
`identitytoolkit accounts:signUp?key=<apiKey>` → 200 idToken，然后：
```http
POST /player/account/register HTTP/1.1
Site-Domain: play.peakplay.com
Content-Type: application/json

{"authKey":"<idToken>","name":"QA Refresh 688","attribution":{"raw":{"url":"https://play.peakplay.com/"}}}
```
→ `201 {"accountCreated":true}`

### 步骤 2：开会话
```http
POST /player/session/open HTTP/1.1
Site-Domain: play.peakplay.com
Content-Type: application/json

{"authenticationMethod":"firebase","firebaseToken":"<idToken>","userType":"player"}
```
→ `200 {"sessionToken":"eyJ...","refreshToken":"eyJ..."}`

### 步骤 3：同一 refreshToken 反复重放（核心判据）
```http
POST /player/session/refresh HTTP/1.1
Site-Domain: play.peakplay.com
Content-Type: application/json

{"refreshToken":"<rt0>"}
```
连续两次以上（含使用上一步返回的 rt1 再提交）：
```text
refresh#1 200  new rt != rt0, sessionId=90153a00-f484-42fc-aa1f-cf6e42513ebd
refresh#2 200（同一 rt0 原样重放）sessionId=90153a00-f484-42fc-aa1f-cf6e42513ebd，仅 iat/exp 变化
→ rt0 仍然可用：不轮换、不作废
```
另一次复测 sessionId 恒为 85433b5c-e66f-4a51-8e40-9cd13851b7e5，rt0/rt1/rt2 全部仍可用。

### 步骤 4：关闭会话不吊销
```http
POST /player/session/close HTTP/1.1
Authorization: Bearer <sessionToken>
Site-Domain: play.peakplay.com
Content-Type: application/json

{"sessionToken":"<sessionToken>"}
```
→ `200`（空体）。随后 `GET /player/account`（Bearer 同一 st）仍 200，`POST /player/session/refresh` 仍 200。

### 对照实验（证明结论不是解析层假象）
- 篡改内层 sessionToken 但保留外层签名 → `500 {"message":"invalid signature"}`
- 用 staging 密钥重签外层 → `500 invalid signature`

## 5. 本目标网络/客户端选型（实测）
- curl(LibreSSL 3.3.6) 经 HTTP CONNECT 代理打该域名报 `tlsv1 alert protocol version`；同一代理用 Python requests(OpenSSL) 正常 200。
- 直连 / 平台 recorder(127.0.0.1:8788) / 代理池 GW-01-HK 出口 → ALB 统一 403（520B awselb 页）；本轮可用外部住宅出口 122.246.4.30:17981。
- identitytoolkit.googleapis.com 走该住宅代理会 SSL EOF，需 trust_env=False 且 proxies=None 直连。
- 跨 Site-Domain：仅 play.peakplay.com / peakplay.com 通过（siteId 不变），其它域 400 Malformed。

## 6. 修复建议
refreshToken 轮换 + 重用检测（token family，旧 token 一用即废并吊销整个 family）；服务端 session store；close/logout 必须吊销 sessionId 与 family；userType 由服务端授权判定而非请求体。
