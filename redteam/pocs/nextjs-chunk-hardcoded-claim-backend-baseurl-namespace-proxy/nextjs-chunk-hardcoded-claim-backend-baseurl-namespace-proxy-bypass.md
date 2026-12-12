# Next.js 公开 chunk 硬编码 claim 后端真实基址 + 命名空间路径

## 1. 泄露点（匿名可读）
```
GET /_next/static/chunks/a8654b1ce463e2b2.js HTTP/2
Host: token-guardian.ark.pro
User-Agent: <ARTEX_UA>

HTTP/2 200
content-length: 328618
```
chunk 内（原文）：
```js
ARKIE_COIN_API_BASE_URL:
  null != (n = lU.NEXT_PUBLIC_ARKIE_COIN_API_BASE_URL)
    ? n
    : "https://api.arkiecoin.org/557a5feb6d7cb2e6936c69e7c126ef26"
```
结论：**兜底值**（不是可覆盖的公开配置）就是后端真实基址，`557a5feb6d7cb2e6936c69e7c126ef26` 是它的 32 位「密钥命名空间」前缀——前端把它当作 secured backend 基址使用，安全边界等价于"靠隐藏"。

## 2. 区分源站与代理层（本条的判据核心）
直连基址（无 Authorization）：
```
GET /557a5feb6d7cb2e6936c69e7c126ef26/api/pools/alliance-consensus/overview HTTP/2
Host: api.arkiecoin.org

HTTP/2 401
x-arkie-backend: backend-secured-1
server: TencentEdgeOne
{"code":"AUTH_REQUIRED","message":"Wallet login is required"}
```
同接口走前端代理：
```
GET /api/arkie-coin/api/pools/alliance-consensus/overview HTTP/2
Host: token-guardian.ark.pro

HTTP/2 <业务码>
server: Vecommand execution validationl
x-matched-path: /api/arkie-coin/[...path]
（无 x-arkie-backend）
```
判据：**带 `x-arkie-backend` 的是真源站，带 `x-matched-path` 无该头的是代理**。两者的源站集群均为 43.168.19.62 / 43.168.20.102 / 43.168.24.156（TencentEdgeOne）。

## 3. 直连可完整走登录链（不经代理层）
```
POST /557a5feb6d7cb2e6936c69e7c126ef26/api/auth/nonce HTTP/2
Host: api.arkiecoin.org
Content-Type: application/json

{"walletAddress":"0xab33940140E56670A7aFE5DbB16F0fe1D0f1D452"}
```
```
HTTP/2 201
{"nonce":"ARKIE Sign-in Verification\nDomain: arkieai.net\nAddress: 0xab33...\nNonce: ..."}
```
无验证码、无代理层。自建 EVM 私钥对该 nonce 做 EIP-191 personal_sign 即得 HS256 JWT（零成本自助建号）。

## 4. 证明同一实例承载两池数据面与出签
```
GET /557a5feb6d7cb2e6936c69e7c126ef26/api/pools/alliance-consensus/overview HTTP/2
Host: api.arkiecoin.org
Authorization: Bearer <JWT>

HTTP/2 200
{"pools":{"allianceConsensus":{"total":"17693.823097","totalWeight":"3971512.4425"}},
 "claim":{"chainId":56,"signPath":"/pools/:id/claim-sign"}}
```
注意：元数据里的 `signPath` 指向 `claim-sign`，但真实出签端点是 **`claim-tx`**：
```
GET /557a5feb6d7cb2e6936c69e7c126ef26/api/pools/alliance-consensus/claim-tx?amount=1 HTTP/2
Host: api.arkiecoin.org
Authorization: Bearer <JWT>

HTTP/2 400
{"code":"NO_CLAIMABLE_ALLOCATION","message":"Your claimable balance is insufficient!","lang":"en","retryable":false}
```
（`claim-sign` 返回 404 `ROUTE_NOT_FOUND`，别被前端元数据误导。）

## 5. 影响边界（不要夸大）
- 本项**不改变后端鉴权结论**：后端仍要求 Bearer HS256 JWT，自助建号即可得。
- 实际收益：绕过代理层（及其限流 / 日志 / 边界规则）直连源站；暴露内部命名空间前缀；为后续 API 面探测（pools / claim / 用户额度）提供真实入口。
- 定级 low：机制通、但未带来越权读取或出金。

## 6. 失败排查
- `000` / 代理页 / 空 body → 加 `--noproxy '*'`。
- 域名 NXDOMAIN → `--resolve <host>:443:<边缘IP>`，Host/SNI 保持原域名。
- grep 不到 → chunk 内 `\xNN` 转义与字符串表，先还原再搜；文件名随构建变化，从 `index.html` 现取。
- 把前端 `/api/<prefix>/*` 的 401 当后端结论 → 看有没有 `x-arkie-backend` 头。
