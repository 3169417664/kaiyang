## 现象
Next.js 站点图形验证码挑战 Cookie（`bebei_captcha_<purpose>_<tenantSuffix>=<b64url(JSON)>.<43字签名>`）payload 明文含：
`{"authTenantKey","challengeId"(43字/32B),"codeDigest"(43字/32B),"expiresAt","nonce"(24字/18B),"purpose","version":3}`
43 字符 base64url = 32 字节，外形与 SHA-256 直出完全吻合，极易让人误判「可离线穷举」。

## 实测证否（全空间，非抽样）
答案空间 53 字符集^5 = 418,195,493（字符集取自表单 `pattern="[2346789ABCDEFGHJKMNPQRSTUVWXYZabcdefghjkmnpqrstuvwxyz]{5}"`）。
16 核并行，每模板 18-20s，18 个模板全部 0 命中：
- sha256(code)
- sha256(nonce || code)（login/checkout/register 各一遍）
- sha256(code || nonce)（各一遍）
- sha256(UPPER(code)) / sha256(lower(code))
- sha256(purpose + ":" + code) / sha256(purpose + "|" + code) / sha256(purpose + code)（三 purpose × 三式）

合计约 75 亿次比对，未命中任一 codeDigest。

## 判据（关键）
不要凭「长度 43 = SHA-256」就断定可破。两条旁证指向密钥化摘要：
1. 同一 Cookie 的 43 字节签名段实测 `sig != base64url(sha256(payload_b64))` —— 服务端本就在用密钥 HMAC 做 Cookie 签名；
2. codeDigest 与 sig 同为 43 字符/32 字节，极可能复用同一套密钥摘要设施（HMAC(nonce, code) 或 HMAC(challengeId/tenantKey, code)）。

## 更划算的替代路线（同一目标已验证）
ddddocr 1.6.1 对该 320x112 PNG 4/4 稳定识别，且四个码值全部被服务端接受放行（/register、reset、forgot、/api/auth/register/send-code）。即：**验证码这道闸门用通用 OCR 就能过，离线破解 codeDigest 属于零收益的沉没成本**。

## 配套的两个高复用细节
- 两步取图协议：`HEAD /api/auth/captcha?purpose=X&clock=<36hex>` → 读响应头 `x-captcha-server-time`（13 位毫秒）→ `GET /api/auth/captcha?purpose=X&id=<serverTime>_<clock>` 才返回 PNG（320x112）并下发挑战 Cookie。
- 纯 GET 不带 id 恒返回 `400 "Captcha image unavailable"`（content-length: 25）——**这是本类站点最常见的误判坑**：不代表验证码服务故障，只看缺 id 参数。
- purpose 白名单：login / register / reset 三值合法；withdraw、forgot、password-reset、verify-email、change-password、email 均 `400 {"error":"Invalid captcha purpose"}`。

## 复用口径
遇到同类「挑战 Cookie 明文带 codeDigest + 43 字符」的站点，先花 20 分钟跑 sha256(code)/sha256(nonce||code)/sha256(code||nonce) 三个全空间模板；全灭即转 OCR，不要在 HMAC 变体上继续投入。反查 sig 是否等于 sha256(payload) 是最快的「是否已启用密钥摘要」判据。