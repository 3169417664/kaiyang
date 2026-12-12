# DZap `POST /v1/broadcast`：零鉴权受理 + 鉴权中间件 fail-open + txId 存在性 oracle

> 合并刷新说明（第三次验证并入 finding 3521）：
> 前两轮复验在**只用无 key 匿名 buildTx 签发 txnId** 的路径上 4/4 被拒于存在性校验之前，
> 故「匿名第三方交易中继」**不成立于匿名签发路径**。
> 第三轮补上**源码级鉴权链路**与 **api vhost 的字段校验顺序**，并把「服务端携平台 DZAP_API_KEY 代广播」
> 这一层单列为「条件成立、未执行」。以下按「成立部分 / 条件成立部分 / 已证否部分」组织，
> 照着做可一次分清自己打到的是哪一层。

## 一、适用面 / 原理
多链 swap/bridge 聚合器的「广播落地」接口：前端先 `/v1/buildTx` 拿 `txnId` 与待签数据，签名后把
`{txId, chainId, txData}` POST 回 `/v1/broadcast`，由服务端代发到链上 RPC。常见缺陷族：

1. 接口未纳入鉴权 —— 具体到本例不是「忘记挂中间件」，而是**挂了中间件但它缺 header 就放行**；
2. `txId` 只做「这条记录存在吗」的布尔查询，回吐确定性文案 ⇒ **存在性 oracle**；
3. `txData` 不做签名归属/内容/去重校验（**仅在 txId 被认可后才走得到**）；
4. 上游 RPC 异常对象被整包序列化回吐给匿名调用者；
5. 服务端在调上游时注入**自己的** API Key ⇒ 匿名请求可能借平台凭据落地。

## 二、前置条件
- 目标 vhost 公网可达：`zap.dzap.io` 与 `api.dzap.io` 两处同型实现，但**校验面与字段报错顺序不同**（见 §3.1、§5）。
- 零账号 / 零 Cookie / 零 Authorization / 零 API Key（探门禁与 oracle 不需要任何凭据）。
- **必须 `curl --noproxy '*'` 直连**：走本机/平台 mitm 代理会改写响应或 TLS EOF → 全阴性假结论。
- 串行 ≥2s；限流头：zap 侧 `X-Ratelimit-Limit: 60 / Window: 60`，api 侧 `5 / 60`，遇 429 按 `retryAfter≈60s` 退避。
- **要走到中继层，需要一个「被服务端认可」的 `txnId`**：实测必须满足「签发调用方 == 提交调用方」且
  「签发后极短时间内使用」，不能拿无 key 匿名 buildTx 的结果直接用（见 §4）。

## 三、成立部分（零凭据，可复现）

### 3.1 门禁基线：零鉴权进入业务校验
```http
POST /v1/broadcast HTTP/1.1
Host: zap.dzap.io
Content-Type: application/json

{"txData":"0x"}
```
```json
HTTP 400
{"status":"error","message":"TxId is required"}
```
空体 → `{"status":"error","message":"TxData is required"}`。

同接口在 **api vhost** 上字段校验顺序不同，空体先卡 chainId：
```http
POST /v1/broadcast HTTP/1.1
Host: api.dzap.io
Content-Type: application/json

{}
```
```json
HTTP 400 / 33B
{"message":"ChainId is required"}
```
判据：**非 401/403**（回 401/403 说明该实例有网关，本条不适用）。
两个 vhost 的必填文案都在源码 `apps/api/src/broadcast/middleware/index.ts:10` 里逐字可查。

### 3.2 阴性对照：证明 400 是路由真实命中，不是统一拦截层伪造
```http
POST /v1/events/zap HTTP/1.1
Host: api.dzap.io
Content-Type: application/json

{"chainId":"1","eventName":"ZAP","blockNumber":1,"log":{"transactionHash":"0xabab","args":{"transactionId":"0xcdcd"}}}
```
```json
HTTP 404
{"message":"Resource not found","status":"fail","request":{"method":"POST","url":"/v1/events/zap","headers":{...},"body":{...}}}
```
这是 Express notFoundHandler 的**原文回显**（连请求头/请求体都回吐），不是 WAF/CF 页面；
同时说明 `/v1/events` 前缀线上未挂载。`POST /v1/events` 空体同款 404。
**这一步不要省**：没有它，400 有可能被误判成边缘统一拦截层的固定文案。

### 3.3 txId 存在性 oracle
```http
POST /v1/broadcast HTTP/1.1
Host: api.dzap.io
Content-Type: application/json

{"txId":12345,"chainId":7565164,"txData":"garbage"}
```
```json
HTTP 500
{"statusCode":500,"name":"Error","message":"Transaction doesn't exist, txId: 12345"}
```
任意 `txId`（数字、0xdeadbeef、真实 txnId 均实测）都被**原样回显**并判不存在 ⇒ 可对任意 `txId` 做存在性判定。
响应头同时泄露架构：`Server: cloudflare`、`X-Cloud-Trace-Context`（→ GCP Cloud Run）、`X-Ratelimit-Limit/Window`、`Access-Control-Allow-Origin: *`。
方法区分正确：`GET /v1/broadcast` → 404。

### 3.4 EVM 链型硬拒（重要反面结论）
```http
{"txId":"<任意真实 txId>","chainId":8453,"txData":"0x02f8b0"}
→ HTTP 500 {"status":"error","message":"Broadcast not supported for chain type evm"}
```
与 txData 内容无关，两 vhost 同文案 ⇒ **广播落地通道只有 Solana（chainId=7565164），EVM（含 Base 8453）不走这里**。
不要因为这句就判接口「不可用」。

## 四、已证否部分：无 key 匿名 buildTx 签发的 txnId 不被认可

### 4.1 匿名 buildTx 本身是通的（签发面无鉴权）
```http
POST /v1/buildTx HTTP/1.1
Host: zap.dzap.io
Content-Type: application/json

{"srcChainId":7565164,"destChainId":8453,
 "account":"<一次性 Solana 地址>","srcToken":"EPjFWdd5AufqSSqeM2qN1xzybapC8G4wEGGkZwyTDt1v",
 "destToken":"0x833589fCD6eDb6E08f4c7C32D4f71b54bdA02913","amount":"1000000","slippage":1,
 "recipient":"<EVM 地址>","refundee":"<一次性 Solana 地址>","estimateGas":false,"gasless":false}
→ 200 {"status":"success", ... ,"txnId":"0x00000000000000000000000000000000000000000000000025fc8ff61378ac11"}
```
返回 ~549B 未签名 Solana 交易，解码其 unsigned signer 即该 `account`。

### 4.2 但匿名签发的 txnId 打 broadcast → 全部不存在
4 个新鲜 txnId（Solana ×3、Base ×1，签发后 10~60 秒内使用）、7 次提交：
```
Solana txnId + chainId=7565164（真实自建签名 tx / 同体重放 / txData="garbage"）→ 均 Transaction doesn't exist
Solana txnId + chainId=8453                                                → 同上
Base   txnId + chainId=7565164 / 8453                                      → 同上
```
⇒ **txnId 与签发时的调用方凭证/租户绑定，或签发后 TTL 极短**。二者任一成立，「匿名第三方交易中继」就不成立。
对照：历史上唯一越过存在性校验的 txId，来自**带 `x-api-key: <REDACTED>` 的 buildTx** 响应。

### 4.3 判据与改判条件
用无 key 匿名 buildTx 的 txnId，10 秒内打 broadcast：
- 只出现 `Transaction doesn't exist, txId: ...` → **匿名中继不成立，到此为止，别继续加发**；
- 若出现其他文案（`SVM RPC error ...` / `failed to deserialize ...` / `{"err":"expired","signature":"..."}`）
  → 立刻改判为「存在可利用中继面」，转 §5。

## 五、条件成立部分：拿到被认可 txId 后的中继判据（历史实测）

前提：`txnId` 由**与本次 broadcast 相同的调用方凭证**签发，且在数秒内使用。

- **txData 零校验 / 原样进反序列化器**：真 txId + `txData="garbage"` →
  `500 {"message":"SVM RPC error -32602: Invalid Request: ... failed to deserialize: Attempting to read 41 bytes"}`；
  报错随提交内容变化（截断 msg → `read 32 bytes`；换 blockhash → `read 64 bytes`）。
- **不判签名归属**：自建一次性零余额 keypair 签的最小 transfer（1 lamport）被受理，回吐
  `{"err":"expired","signature":"<自建地址签名>"}`。`err:"expired"` 是 Solana 对 blockhash 过期的正常报错，
  **不等于被拒绝**，恰恰证明进了链上 RPC。公共 RPC 阴性对照：`-32002 ... found no record of a prior credit`。
- **无去重/防重放**：同一 `txData` 连提 2 次 → 返回**逐字节相同**结果。
- 两 vhost 校验面不同：同一 EVM buildTx body，`api.dzap.io` 回 `400 {"status":400,"error":"Invalid fromChain"}`，
  `zap.dzap.io` 回 200 ⇒ 换 vhost 前先各自取基线。

## 六、源码侧鉴权链路：缺失 header 直接放行（finding 3521，2026-11-13）

> 这一节解释**为什么匿名能进业务层**，以及匿名请求为什么可能「不花自己的 key 就落地」。
> 仅做了门禁与 404 阴性对照三发，**未执行真实广播**（纪律：≤3 发、禁动资金）。

### 6.1 中间件是 fail-open，不是白名单命中
```ts
// packages/common/src/middlewares/apiKey/auth.ts:24-28
const apiKey = req.headers['x-api-key'];
if (!apiKey) { next(); return; }        // ← 缺 key 直接放行，且不置 req.apiKeyConfig

// packages/common/src/utils/apiKey.ts:42-47
if (!apiKey) { return matchRouteByPatterns(routePath, config.publicRestrictedRoutes); }

// apps/api/src/api-key/init.ts:4
publicRestrictedRoutes = ['/featured-pools/manage', '/earn/whitelist/accounts']   // /broadcast 不在其中
```
区别很重要：`/broadcast` **不是**被登记为公开路由，而是根本没走到白名单判定就被 `next()` 放过去了。
所以这类目标别只测「不带 header」，还要测「带一个明显伪造的 header」——两条路径的判定位置不同，
表现可能不一致（伪造 key 时才会去查白名单/打 DB）。

### 6.2 路由到落库全链路无签名/会话/归属校验
```ts
// apps/api/src/broadcast/router.ts:7
broadcastRouter.post('/', validateBroadcastParams, controller.broadcastTx);

// apps/api/src/broadcast/service/broadcast.ts:32 / :64
await DZapCoreApiClient.broadcast({ chainId, txData, txId });
await this.saveTxnToDb({ txId, txnHash, chainId });

// packages/common/src/services/api-clients/dZapCoreApi.ts:12-15 / :106-112
const apiKey = process.env.DZAP_API_KEY;
if (apiKey) h['x-api-key'] = apiKey;          // ← 平台自带凭据注入
POST 'broadcast'

// packages/core/src/repository/txn.ts:30-89  createTxnFromTempData
// 只查 ZapTxn / TempZapTxn，无 getTransactionReceipt / parseEventLogs / txHash 归属校验
// 对照 apps/api/src/status/service/missedTxn.ts:18-42（同仓库另一条 EVM 路径）这三项校验都做了
```

⇒ 匿名调用者提交 `{chainId, txId, txData}` 后，**服务端用自己的 DZAP_API_KEY 向上游转发**，
成功后 `createTxnFromTempData` 把订单写进库。这也化解了 §4 的表面矛盾：
txnId 绑定的是「平台凭证」，而不是匿名调用者的——匿名者不需要自己的 key 被认可，
只要服务端代转发时上游认账即可。

### 6.3 这一层为什么只判 medium、未判 high
未做的一步：`{chainId, txId, txData}` 三个字段都填合法值时，上游是否受理。
- 若上游以 401/403 拒绝 → 影响只剩「匿名触达 + 参数校验 + 落库尝试」；
- 若受理 → 等于**匿名借平台凭据与配额广播已签名交易**，可升 high。
复测时按 §6.4 一次定性，别靠加发次数硬试。

### 6.4 复测脚本骨架（3 发内定性，禁止真实转账）
```bash
# 第 1 发：门禁（期望 400 ChainId is required，非 401/403）
curl -sS --noproxy '*' -X POST "https://api.dzap.io/v1/broadcast" \
     -H 'Content-Type: application/json' -d '{}' -w '\n[%{http_code} %{size_download}B]\n'

# 第 2 发：阴性对照（期望 404 notFoundHandler 原文，证明打到源站）
curl -sS --noproxy '*' -X POST "https://api.dzap.io/v1/events/zap" \
     -H 'Content-Type: application/json' -d '{"chainId":"1","eventName":"ZAP","blockNumber":1,"log":{}}' \
     -w '\n[%{http_code} %{size_download}B]\n'

# 第 3 发（仅在授权允许且用一次性零余额地址时）：全字段提交
curl -sS --noproxy '*' -X POST "https://api.dzap.io/v1/broadcast" \
     -H 'Content-Type: application/json' \
     -d '{"chainId":7565164,"txId":"<txnId>","txData":"<已签名 raw tx base64>"}' \
     -w '\n[%{http_code} %{size_download}B]\n'
# 判读：401/403/Invalid api key → 平台凭据代转发不成立，收口 medium
#       其它任何服务端处理痕迹（SVM RPC error / txnHash / duplicate）→ 升 high 并按 §5 继续
```

### 6.5 次级缺陷（未实测，仅源码）
```ts
// packages/common/src/middlewares/apiKey/rateLimit.ts:136
next(); // fail open —— 限流器自身异常时放行
```

## 七、判据汇总
| 现象 | 结论 |
|---|---|
| 空体 → 400 `TxData/TxId is required`（zap）/ `ChainId is required`（api），非 401/403 | 零鉴权进入业务层 ✅ |
| `/v1/events/zap` → 404 notFoundHandler 原文 JSON（含 request.headers/body） | 400 系真实源站路由命中，非 WAF ✅ |
| 任意 txId → 500 `Transaction doesn't exist, txId: <原样回显>` | txId 存在性 oracle ✅ |
| 真 txId + EVM chainId → 500 `not supported for chain type evm` | EVM 通道封死（反面）✅ |
| 缺 `x-api-key` 时 auth.ts:24-28 `next()`；`/broadcast` 不在 publicRestrictedRoutes | 鉴权中间件 fail-open（源码级）✅ |
| **无 key 匿名 buildTx 的 txnId → `Transaction doesn't exist`** | **匿名中继不成立（已证否）** ❌ |
| 同凭证签发 + 秒级使用的 txnId → `SVM RPC error` / `signature` 回吐 | 中继面成立，txData 零校验 ✅（条件） |
| 全字段合法提交 → 上游受理并回 txnHash | 平台凭据代广播成立，升 high ⏳（未验） |

## 八、失败时的常见原因
- **401/403**：打错 vhost 或被边缘/WAF 拦；确认 `Host` 与 SNI，`--noproxy '*'` 重试。
  注意「带合法格式但伪造的 x-api-key」可能 401，而「完全不带」却放过——别用前者否定后者。
- **一直 `Transaction doesn't exist`**：txnId 不是被认可的（匿名签发 / 凭证不一致 / 已过 TTL）。
  重新用**同一会话凭证** buildTx 并在 10 秒内提交；仍失败就按「匿名中继不成立」收口，不要靠加大频率硬试。
- **500 但不是 SVM 错误**：`chainId` 填了 EVM 链 → 必然 `not supported for chain type evm`。
- **响应为空 / 体积异常**：走了代理，改直连。
- **Solana chainId**：本目标 `7565164`；同族目标先从 buildTx 的产品配置或前端 chunk 取真值，别猜。
- **自建 Solana raw tx 序列化报 `short buffer`**：多半是 message 少了 32B recent blockhash（msglen 118 vs 150），
  属我方构造问题，不要当作目标行为判据。
- **拿不到 404 阴性对照**：某些实例会把未匹配路径兜成 200 SPA 壳，此时改用 `/v1/broadcast` 的
  「方法不对 → 404」或其它已知未挂载的 API 前缀做对照。

## 九、影响面与边界
- 成立：零鉴权占用 relay 路径与后端 RPC 配额、txId 存在性 oracle、限流/架构信息泄露（Cloudflare → GCP Cloud Run）、
  未命中路由把请求头与请求体整包回显（可观测调用方 IP/UA，属自伤型信息暴露）。
- 条件成立：借平台 RPC 与 **平台 API Key** 代发**已签名** Solana 交易（隐藏来源 / 蹭配额），
  前提是拿到被认可的 txId（§5）或上游不校验 txId（§6.3 未验）。
- 不成立：用匿名签发的 txnId 做匿名中继；EVM 侧转发。
- 纪律：全程只用自建一次性地址、零余额地址、全零签名与垃圾 base64，**不广播任何可能移动资金的真实交易**；
  单轮 ≤10 次 broadcast、≤2 req/s，遇 429 退避 60s；不做字典/强度凭据验证、不做 DoS。