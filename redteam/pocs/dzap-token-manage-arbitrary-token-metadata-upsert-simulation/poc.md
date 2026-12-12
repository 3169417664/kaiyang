# DZap `POST /v1/token/manage`：仅凭后台会话即可 upsert 任意自建 token 的元数据，并直通报价模拟层与金额换算

**一句话**：`/v1/token/manage` 的 `action=add` 是平台里**唯一一个"改资金路由参数"却只挂会话、不挂第二道 EOA 签名**的写面。任意自建 `contract` 地址都能落一条 token 记录，`decimals(0-255)` / `balanceSlot` / `allowanceSlot` 全部由请求体指定；写入后经云存储 bucket 落盘并 `fetchTokenLists()` 立即回灌内存，`balanceSlot/allowanceSlot` 直接进入 `eth_call` 的 `stateOverride.stateDiff`（余额/授权模拟），`decimals` 进入 `parseUnits/formatUnits` 金额换算。

**与既有条目 kb#28992 的差异（先看这条再决定读不读下文）**：
- kb#28992 是**面**的结论——把 8 个 router 的中间件链扫一遍，得出"token/manage 属于 5 组无第二签名写面之一"，只到"可写"这一层，请求体结构只给了一小段注释。
- 本条是**点**的深挖——`add` 的 upsert 语义（主键=contract、已存在才拒绝、不校验代码/流动性）、`decimals` 与 slot 字段的校验边界、以及**写入值流向 stateOverride 模拟层与 decimals 换算的具体调用链**。复用时应把两条当"索引 + 详情"接续使用，不是重复。

---

## 1. 前置条件

| 项 | 要求 |
|---|---|
| 会话 | 一枚 `role=fullAccess`、`routes=[{"method":"*","path":"/{*path}"}]` 的后台 Bearer（取法见 kb#28980 / kb#29188：MongoDB 写 `adminportalusers` 行，或直写 Redis `admin_portal_session_<sha256(token)>` 后在册管理员地址） |
| 出网 | `curl --noproxy '*'` / `urllib ProxyHandler({})`；走 mitm 会被边缘改写 → 假阴性 |
| 源码（强烈建议） | 目标 `core-backend` 的 TS 源或 dist（本条全部结论来自源码，没有源码也能按第 3 节发包验证，但判不了"能影响到哪一层"） |
| 口径 | **本条原验证是 0 发包**。复用时若只需证明可达，用 400/401 差分即可；**不要**在真实生产上真写一条 token（会污染 `dzap-tokens-bucket` 且立即被报价服务读取） |

---

## 2. 源码复现路径（本条的实际复现方式，0 发包）

```bash
SRC=<ALL_SRC.txt 或 core-backend 源码根>
# ① 中间件链：确认只有会话，无第二签名
grep -n "router.post('/manage'" $SRC
# 期望：router.post('/manage', requireAdminSession, validateTokenManagementRequest, controller.manageToken)
grep -nE "validate[A-Za-z]*Signature" $SRC | grep -i token   # 期望：无命中

# ② 入参 schema：decimals 与 slot 都是客户端可控
grep -n "addDataSchema\|decimals: z.number()\|tokenSlotSchema" $SRC
# 期望：decimals min(0).max(255)；balanceSlot/allowanceSlot = tokenSlotSchema(...).optional()

# ③ upsert 语义：主键=contract，唯一拒绝条件是"已存在"
grep -n "Token with contract" $SRC
grep -n "acc\[token.contract\]" $SRC

# ④ 落盘 + 回灌
grep -n "updateTokensData\|fetchTokenLists" $SRC
grep -n "dzap-tokens-bucket" $SRC

# ⑤ 消费面（决定危害层级）
grep -c "getLocalTokenDetails(" $SRC
grep -n "generateStateOverrideFromTokens" $SRC
grep -n "computeTokenSlotKey" $SRC
grep -n "canSimulate" $SRC
grep -n "parseUnits\|formatUnits" $SRC | grep -i decimal
```

### 关键源码事实（换 build 后按同样语义找，不要抄行号）

1. `src/app/token/router.ts` — `router.post('/manage', requireAdminSession, validateTokenManagementRequest, controller.manageToken)`。同文件里 `router.post('/refetch', controller.updateTokenLists)` **完全没挂中间件**（零鉴权可触发 token 列表重拉）。
2. `validateTokenManagementRequest` — `action ∈ {add,update,remove,reorder}` 分派到不同 zod schema；`chainId` 必须属于 `supportedChainIds`；`data.contract` 必填并过 `validateAddressByChainId({isToken:true})` → `formatToken(address, chainId)` 归一化；`addDataSchema` 含 `decimals: z.number().min(0).max(255)`、`balanceSlot/allowanceSlot: tokenSlotSchema('BalanceSlot'/'AllowanceSlot').optional()`（值可以是整数，也可以是 `{layout:'solidity'|'vyper'|'erc7201', base:'<decimal string>'}`）。
3. `TokenManagementService.addToken` — 唯一前置是 `if (currentTokens[contractAddress]) throw new Error(\`Token with contract ${contractAddress} already exists\`)`；随后 `newToken` 直接取 `tokenData.balanceSlot / allowanceSlot / decimals`，`balance:'0'`、`price:null`。
4. `saveTokens(chainId, tokensArray)` — `tokensArray.reduce((acc, token) => { acc[token.contract] = token })` → `factory.updateTokensData(chainId, updatedTokensObject)` → 云存储 `{bucket: 'dzap-tokens-bucket', fileName: \`${chainId}_tokens.json\`}` → `await fetchTokenLists()`（立刻回灌内存 token map，无需等重启）。
5. `common/utils/stateOverride.ts::generateStateOverrideFromTokens` — 对每个非 native token：`const { allowanceSlot, balanceSlot } = getLocalTokenDetails(chainId, formatToken(tokenAddress, chainId)) ?? {}`；`isValidTokenSlot(allowanceSlot)` → `computeTokenSlotKey({slot, kind:'allowance', owner: sender, spender: contractAddress})` → push 进 `stateDiff`；`balanceSlot` 同理（`kind:'balance'`）。最终返回 `[{balance: nativeBalance, address: sender}, ...state]` 作为 `eth_call` 的 stateOverride。
6. `quotes/EvmQuoteSimulator.canSimulate` — `isValidTokenSlot(tokenDetails?.balanceSlot) && isValidTokenSlot(tokenDetails?.allowanceSlot)` 决定是否走模拟。
7. `decimals` 参与 `parseUnits/formatUnits`（金额换算：请求金额 → 最小单位、链上返回 → 人类可读）。

---

## 3. 发包验证（会话在手时；**只做可达性，不真写**）

```bash
H='https://api.dzap.io'; TOK='<fullAccess Bearer>'
J='Content-Type: application/json'; O='Origin: https://<admin-portal-domain>'

# 0) 负控：无会话 → 必须 401（证明打的是真管理面）
curl -sS --noproxy '*' -X POST "$H/v1/token/manage" -H "$J" -H "$O" \
  -d '{"action":"add","chainId":8453,"data":{"contract":"0x0000000000000000000000000000000000000001","name":"x","symbol":"X","decimals":18}}' \
  -w '\n[%{http_code} %{size_download}B]\n'
# 期望 401 {"error":"Not signed in"}

# 1) 有会话 + 缺字段 → 期望 400 且文案点名缺什么（= 已越过 requireAdminSession 进 schema 层）
curl -sS --noproxy '*' -X POST "$H/v1/token/manage" -H "$J" -H "$O" -H "Authorization: Bearer $TOK" \
  -d '{"action":"add","chainId":8453,"data":{}}' -w '\n[%{http_code} %{size_download}B]\n'
# 期望 400 "Token name is required" / "Valid contract address is required"

# 2) 边界探针（不落库）：decimals 越界应被 zod 拒
#    decimals:256  → 400 "Valid decimals value (0-255) is required"  ⇒ 说明 0-255 是唯一约束
# 3) 读到已有条目（只读，验证 upsert 主键语义）：GET /v1/token/tokens?chainId=<id>
```

> **红线**：第 3 步之后不要再发 `action:add` 的成功请求。一旦写入，`fetchTokenLists()` 立刻回灌，前台报价/构单就可能读到这条伪造 token；`dzap-tokens-bucket` 里的 `${chainId}_tokens.json` 也会被真实改写。要证明"能写"，用源码 + 400/401 差分即可，**不要**用生产写入做证据。

---

## 4. 判据（缺一条就别下"可写"结论）

1. `router.post('/manage', ...)` 的中间件列表里**只有** `requireAdminSession` + `validateTokenManagementRequest`，全文件无 `validate*Signature`。
2. `addDataSchema` 里 `decimals` 是 `0..255` 闭区间、`balanceSlot/allowanceSlot` 是 optional 的自定义 slot schema —— 即"值由客户端定"。
3. `addToken` 的拒绝条件只有 `currentTokens[contractAddress]` 已存在；**没有**"地址必须有代码 / 必须已在 token list / 必须有流动性 / 必须与链上 decimals 一致"的任何校验。
4. `saveTokens` 的落盘 key 是 `token.contract`，且 `updateTokensData` 后紧跟 `fetchTokenLists()`（写入即生效，不需要重启或人工刷新）。
5. 消费链闭合：`getLocalTokenDetails → generateStateOverrideFromTokens → stateDiff`，且 `canSimulate` 用 slot 有效性做门。

---

## 5. 危害分层（为什么是 medium 而不是 high，以及什么条件下升 high）

**已证明（source-level）**
- 平台级 token 元数据注入面：任意自建合约地址可进入平台的 token map。
- `balanceSlot/allowanceSlot` 进入 `eth_call` 的 `stateOverride.stateDiff` → 直接影响**报价模拟**看到的余额/授权。
- `decimals` 进入 `parseUnits/formatUnits` → 直接影响金额换算（同一串数字按不同精度解释，差 10^n）。

**未证明（本轮没做，复用时必须自己补）**
- `/v1/token` 列表、`/v1/quotes`、`/v1/buildTx` 是否真的消费这条伪造条目，并把错误的 decimals/slot 带进**实际下发的 calldata**。
- 若能把 `decimals` 偏置与真实 token 的 `contract` 组合（例如先 `remove` 再 `add` 同地址、或以 `update` 改已存在条目），危害就从"模拟层污染"升级为"用户签名金额与链上实际金额不一致"→ 可升 high/critical。这条**未验证**，别直接写成结论。

**组合链（本条真正的用法）**
```
kb#29188 / kb#28980（拿 fullAccess 会话）
        └─► 本条 token/manage add/update（注入 decimals + slot）
                └─► getLocalTokenDetails → stateOverride.stateDiff / parseUnits
                        └─► /v1/quotes 模拟结果、/v1/buildTx 下发 calldata（待验）
```
单看本条只有 medium；串上"会话伪造"才是完整的平台级注入面。

---

## 6. 失败时的常见原因

| 现象 | 根因 | 处理 |
|---|---|---|
| `401 {"error":"Not signed in"}` | Bearer 过期（12h）/ 被吊销 / Redis 会话键被清 | 回 kb#29188 重新写会话；会话是实时读库的 |
| `403 {"error":"Insufficient permissions"}` | 角色不是 fullAccess，或 `adminportalroles.routes` 没给通配 | 查该 role 的 routes；本条依赖 `{"method":"*","path":"/{*path}"}` |
| `400 "Invalid chainId"` | chainId 不在 `supportedChainIds` | 先用 `GET /v1/chains` 取合法 chainId（该接口零鉴权） |
| `400 "Invalid contract address"` | `validateAddressByChainId(isToken:true)` 拒了（长度/校验和/EVM 格式） | 用 `formatToken` 等价形态（小写 0x + 40 hex），Solana 走 base58 分支 |
| `400 "BalanceSlot must be a non-negative integer or {layout...}"` | slot 形态不对 | 用整数，或 `{"layout":"solidity","base":"<十进制字符串>"}` |
| `409/400 "Token with contract ... already exists"` | 该 contract 已在 map 里（add 是 upsert 的"仅插入"半支） | 改走 `action:update`；或换一个尚未登记的地址 |
| 写入成功但报价没变化 | `fetchTokenLists()` 失败 / 多实例内存不共享 / 打到了另一 region 的实例 | 用 `POST /v1/token/refetch`（源码里**零鉴权**）触发重拉；并确认请求落在同一 Cloud Run 实例族 |
| 源码里找不到这些符号 | 目标 build 已重构（改名/换框架） | 按语义找：`post('/manage'` + `requireAdminSession`；`decimals` 上下界；`acc[token.contract]`；`stateDiff` |

---

## 7. 溯源

- finding_id=3992 / task#233，`finding_checks.verdict=verified`、`findings.status=confirmed`，severity=medium，vuln_class=business-logic（本节按 app-audit 归类：结论来自源码审计而非运行态利用）。
- 审计工件：`/root/artex/data/tasks/233/i125128/src/ALL_SRC.txt`（2026-11-12 core-backend 全量源码落盘），2026-11-13 本机 grep + sed 逐段核对。
- 关联：kb#28992（管理面 12 接口枚举 + 8 个 router 的中间件分层，本条是其 5.3 节 `token/manage` 那一行的展开）、kb#29188（Redis 写 `admin_portal_session_*` 伪造 fullAccess 会话）、kb#28980（MongoDB 写管理员行 + SIWE 换 Bearer）。