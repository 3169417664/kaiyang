# DZap integrator portal：/v1/portal/fees 与 /profile 漏挂第二道 EOA 签名闸

**一句话**：integrator 自助门户的设计意图是「敏感写操作 = 会话 + 一道 owner 钱包现签」，但该闸门只落实在
`PUT /v1/portal/fee-address` 上；`PUT /v1/portal/fees`（改商户费率）与 `PUT /v1/portal/profile`（改商户资料）
只挂了会话中间件，于是「一条可伪造的 Redis 会话」就足以改库并写下 audit 记录。
危害上限为 **medium**：改不了收款地址，也打不到资金下发链路。

- 本条**不覆盖**会话怎么拿：Redis 直写伪造的同族原语见 kb#29188（admin_portal_session_*），
  本条用的是 integrator 侧键名 `portal_session_<sha256(token)>`，取值口径相同。
- 本条与 kb#28992（后台 `/v1/*` 管理面「有无第二签名」分层）是**不同路由族、不同中间件**：
  那边是 `requireAdminSession` + `*_ADMIN_ADDRESSES` 白名单；这边是 `requireIntegratorsPortalSession` + owner 自签。

---

## 1. 前置条件（缺一条就打不动）

| 项 | 要求 |
|---|---|
| Redis 写权限 | 能写该 core-backend 实例的 Redis（本例凭据来自镜像 `/workspace/.env` 的 `RL_REDIS_PASSWORD`，拉层链见 kb#28970） |
| 会话键 | `portal_session_<sha256(token)>` = `<ownerAddress>`，值为**合法 EVM 地址字符串**（服务端只做 `isAddress` 形状校验） |
| 目标 integrator | `app.integrators` 中存在 `ownerAddress` 字段且 `isActive=true` 的行；否则 `requireIntegratorsPortalIntegrator` 直接 404，**到不了 controller** |
| 出网 | 直连：`curl --noproxy '*'` / `urllib ProxyHandler({})`。走代理会被边缘改写 → 全阴性假结论 |

> ⚠ 本条最容易被误判成 high 的地方就在第二行：**当前生产 `app.integrators` 18 行里 `ownerAddress` 存在数 = 0**，
> 即前置未满足 —— 这是它被判 medium 而不是 high 的直接原因。换目标时先查这一列，再决定要不要花时间。

---

## 2. 判据设计（先证「闸门存在」，再证「这里没闸」）

只测一个无返回的 200 是不够的。正确姿势是**同族路由差分对照**：
同一枚 token、同一套头、只换路径。

```bash
H='https://api.<domain>'; TOK='<token>'; J='Content-Type: application/json'
TS=$(date +%s%3N)

# 对照组：收款地址（有闸）
curl -sS --noproxy '*' -X PUT "$H/v1/portal/fee-address" -H "Authorization: Bearer $TOK" -H "$J" \
  -d "{\"address\":\"0x0000000000000000000000000000000000000001\",\"timestamp\":$TS}"
#   → 400 {"error":"signature must be a string"}（或 timestamp 类）
#   带 65 字节随机 signature → 401 {"error":"Invalid signature"}

# 实验组：费率（无闸）
curl -sS --noproxy '*' -X PUT "$H/v1/portal/fees" -H "Authorization: Bearer $TOK" -H "$J" \
  -d "{\"feeMode\":\"flat\",\"fee\":{\"bps\":1},\"timestamp\":$TS}"
#   → 期望 200 + integrator 视图；app.integrators.services.swapBridge.fee.bps 变为 1

# 实验组：资料（无闸）
curl -sS --noproxy '*' -X PUT "$H/v1/portal/profile" -H "Authorization: Bearer $TOK" -H "$J" \
  -d "{\"projectName\":\"<自建标识>\",\"email\":\"<自建邮箱>\",\"timestamp\":$TS}"
```

**判据三件套（缺一不可）**
1. 对照组在缺 `signature` 时被拒（400/401）——证明签名闸在该服务里真实存在且能拦。
2. 实验组在缺 `signature` 时 200，且**回读库确认字段真的变了**（只看 200 会被业务层「假成功」骗）。
3. `app.integratorauditlogs` 新行：`signerAddress` = 会话地址，而 `signedMessage` / `signature` 长度为 0
   —— audit 自己的字段结构就承认了这次写没有签名。

---

## 3. 源码级定位（本例的判据来源，也是换目标时最省时的做法）

线上部署产物与仓库 HEAD 逐函数一致时，可直接读中间件链：

`dist/src/app/integrator-portal/router.js`

```js
const owner = [requireIntegratorsPortalSession, requireIntegratorsPortalIntegrator];
router.put('/profile',     owner, validateIntegratorsPortalProfileBody, controller.updateProfile);
router.put('/fees',        owner, validateIntegratorsPortalFeesBody,    controller.updateFees);
router.put('/fee-address', owner, validateIntegratorsPortalFeeAddressBody,
           signature_1.validateIntegratorsPortalFeeAddressSignature,    controller.updateFeeAddress);
//                         ↑ 只有这一条挂了第二签名
```

`dist/src/app/integrator-portal/controller.js`

```js
// :235  第 4 参 signed 可选 —— 这就是「漏挂」在 service 层的表现
updateService = async (before, service, signerAddress, signed) => { ... recordIntegratorAudit({..., signerAddress, ...signed }) }

// :113  改资料：只传 signerAddress，没有 signedMessage / signature
recordIntegratorAudit({ integratorId: before.integratorId, action: 'update', before, after, signerAddress: address });

// :136  改费率：updateService 的第 4 参根本没传
const after = await this.updateService(before, nextService, address);

// :146  改收款地址：这才是设计意图里的样子
{ signedMessage: res.locals.portalSignedMessage, signature: body.signature }
```

`middleware/signature.js` 的注释自述了设计意图，恰好证明覆盖范围只有一处：

> "Sensitive changes need a fresh signature from the owner wallet on top of the session,
> so a stolen session token alone cannot redirect fees."

**可迁移的 grep 套路**（换任何「会话 + 部分接口再加钱包签名」的后台都适用）：

```bash
R=<dist 或 src 目录>
grep -nE "router\.(get|post|put|patch|delete)\("   $R/app/*/router.js   # 全路由 + 中间件链
grep -rn  "validate[A-Za-z]*Signature"             $R/app/*/router.js   # 哪些路由有第二签名
grep -rnE "updateService|recordIntegratorAudit"    $R/app/*/controller.js
grep -rn  "_ADMIN_ADDRESSES\|_ADMIN_SIGNATURE"     $R/common/config/     # 白名单/公钥来源
```

判定口径：**同族路由里只有一条挂签名校验 ⇒ 先假设其余是漏挂**，再用第 2 节的差分请求确认
（也可能是全局无闸，那结论要降级重写）。

---

## 4. 会话为什么「可伪造」（前置原语，不在本条重复展开）

`dist/src/common/services/walletSession.js` 的 `getSession` 只做两件事：

```js
const v = await client.get(sessionKey(token));   // 就是把 token 哈希后 get 一次
return isAddress(v) ? v : null;                  // 只校验形状，是地址就认
```

- 不校验该 token 是否由本方签发（无签发记录、无一次性 nonce 校验）
- 不绑 IP / UA / Origin
- ⇒ **能写生产 Redis 就等价于持有合法 portal 会话**，拿到的身份就是键值里那个 `ownerAddress`

同族键名对照：后台侧 `admin_portal_session_*`（kb#29188），商户侧 `portal_session_<sha256(token)>`。
两者服务端读取逻辑同构，只是身份落到不同集合。

---

## 5. 危害边界（写清楚，避免误报成 high/critical）

**能做的**
- `/fees`：改 `feeMode` / `fee.bps`（受 `maxIntegratorFeeBps` 上限约束）
- `/profile`：改 `projectName` / `email` / `website` / `social` / `description`
- 两者都会写下 audit 行（无签名），可用来判断「历史上是否已被这样写过」

**做不到的**
- **改不了 `fee-address`**（收款地址），这条有签名闸 —— 所以**不等价于目标④（改收款地址 / 动热钱包）**
- 打不到 KMS、热钱包私钥、订单库、商户密钥（这些在别的层，见 kb#28992 第 6 节的分层结论）
- 若目标 integrator 无 `ownerAddress`，连第一层都进不去

**为什么还是 medium**：它是「资金流向相关配置的写权限被降级为单因子」，一旦某商户补上
`ownerAddress`，同一条链就能在无 owner 私钥的情况下改其费率；且此类漏挂是**结构性**的
（service 层参数 optional 就能绕），不易被一次修复覆盖到所有路由。

---

## 6. 失败时的常见原因

| 现象 | 根因 | 处理 |
|---|---|---|
| `404`（不是 401/400） | `requireIntegratorsPortalIntegrator` 查不到该 ownerAddress 行 / `isActive != true` | 先查 `app.integrators` 的 `ownerAddress` 列；无行就到此为止（前置未满足） |
| `401`｜`Unauthorized` | Redis 键名/哈希算错、值不是合法 EVM 地址（`isAddress` 形状不过）、或键已过期 | 用 `sha256(token)` 小写 hex 拼键；值用 `0x` + 40 hex；先打只读 portal 路由自检 |
| `400 signature must be a string` | 打到了**有闸**的那条（多半是 `fee-address`） | 这是对照组应有的结果，不是失败 |
| 200 但库值没变 | 业务层假成功 / 打到边缘缓存 / 打错 vhost | 回读 Mongo 确认；确认 Host 是 API 主机；`--noproxy '*'` |
| 429 | 边缘限流 | 串行 ≥0.4s，退避 60s，不要并发 |
| 全部通但 audit 有 signature | 与本条描述不一致 | 说明线上部署 ≠ 本 dist，本结论作废，转实测重判 |

---

## 7. 证伪条件（必须写进报告）

若 `PUT /v1/portal/fees` 或 `/v1/portal/profile` 在**不带 `signature` 字段**时
返回 `401` / `400`（而不是 200），即线上部署与本条依据的 dist 不同、或另有网关强制签名，
则本结论**不成立**，需以实测替代源码判读。同一份 dist 与仓库 HEAD 也需重新对版本
（本例 HEAD = `521e142`，逐函数比对一致）。

---

## 8. 红线

- 写操作只落在**自有/授权**的 integrator 行上；改前记录原值，测完回置。
- `bps` 不要顶格（受 `maxIntegratorFeeBps` 约束，顶格会直接影响真实分账）。
- 不打印、不落盘 Redis 密码、Bearer、私钥；正文/报告统一 `<REDACTED>`。
- 不做口令强度验证 / 字典爆破；本条全程零口令。
- 报告里给**源码行号 + 中间件链**，不要只写「接口未鉴权」。

---

## 9. 溯源

- finding_id=4039 / task#233，`finding_checks.verdict=verified`、`findings.status=confirmed`。
- 证据：线上部署层 `core-backend/L09_521f0f9cfd3a01e6.bin` 解包后的
  `dist/src/app/integrator-portal/{router.js,controller.js,middleware/signature.js}`，
  与 git HEAD `521e142` 源码逐函数一致。
- 生产只读观测（pymongo）：`app.integrators` 18 行 / `ownerAddress` 存在数 0；
  `app.integratorauditlogs` 9 行 `signedMessage`、`signature` 长度均为 0。
- 会话原语：`dist/src/common/services/walletSession.js`（`getSession` 仅 get + isAddress）。
- 同族可组合：kb#29188（Redis 直写伪造 `admin_portal_session_*`）、kb#28992（后台管理面无第二签名写面分层）、
  kb#28970（镜像 `.env` → 生产凭据）。