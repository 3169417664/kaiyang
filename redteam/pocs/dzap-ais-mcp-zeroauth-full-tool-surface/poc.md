# DZap ais.dzap.io /mcp 零鉴权 MCP 服务器（Streamable HTTP）

## 0) 前置条件
- 端点：`https://ais.dzap.io/mcp`
- 栈指纹：`server: cloudflare`（边缘）+ `x-powered-by: Express` + `x-cloud-trace-context`（GCP Cloud Run 回源）
- 零账号、零 Cookie、零 Authorization、零 api-key
- **必须直连**：`curl --noproxy '*'`。平台 mitm 代理对该域无抓包记录，走代理常见 000 / TLS EOF / 响应被改写 → 全阴性假结论
- 请求头必须带 `Accept: application/json, text/event-stream`（MCP Streamable HTTP 规范要求，缺则 406 或拿不到 SSE 帧）
- 请求方法是 POST（不是 GET）；串行 ≥1s

## 1) 判定链（四步，每步独立可证）

### ① 匿名握手：服务端无条件签发会话
```bash
H='https://ais.dzap.io'
A=(-sk --noproxy '*' -m 30 -H 'Content-Type: application/json' -H 'Accept: application/json, text/event-stream')
curl "${A[@]}" -D h1.txt -X POST "$H/mcp" -d '{
  "jsonrpc":"2.0","id":1,"method":"initialize",
  "params":{"protocolVersion":"2024-11-05","capabilities":{},"clientInfo":{"name":"probe","version":"1.0"}}}'
SID=$(grep -i '^mcp-session-id:' h1.txt | tr -d '\r' | awk '{print $2}')
```
期望 `HTTP/2 200`，`content-type: text/event-stream`，响应头出现 `mcp-session-id: <server-issued>`，
body 为 `event: message` + `data: {"result":{"protocolVersion":"2024-11-05","capabilities":{"tools":{"listChanged":true},"resources":{"listChanged":true},"prompts":{"listChanged":true}},"serverInfo":{"name":"dzap-mcp-server","version":"1.0.0"}},"jsonrpc":"2.0","id":1}`

**判据**：没有 Origin / Referer / Authorization 校验，session 完全由服务端主动发放 → 整个 MCP 面没有身份层。

### ② 负控：session 是唯一门槛（而它可自助获取）
```bash
curl "${A[@]}" -X POST "$H/mcp" -d '{"jsonrpc":"2.0","id":2,"method":"tools/list","params":{}}'
```
期望 `HTTP 400`，`{"jsonrpc":"2.0","error":{"code":-32000,"message":"Bad Request: No valid MCP session found. Send initialize first."},"id":null}`

这一步很关键：它证明服务端**不是**"什么都不校验随便用"，而是把 session 当唯一门槛；而①已经证明这个门槛任何人都能跨过。

### ③ 工具面全量枚举
```bash
curl "${A[@]}" -H "Mcp-Session-Id: $SID" -X POST "$H/mcp" \
  -d '{"jsonrpc":"2.0","id":10,"method":"tools/list","params":{}}' -o tools.sse
```
期望 `200`，约 14.6 KB，`21` 个工具。重点看这几个（名称/annotations/required 都要记）：

| 工具 | readOnlyHint | required | 性质 |
|---|---|---|---|
| `GetAllSchedulesTool` | true | `[]` | 读全部调度记录（无 user 维度） |
| `SheluderTool` | **true（误标）** | `userId, chain, action, data, timeTrigger` | **写面**：向生产调度表写入，`userId` 由调用方任意指定，无归属校验 |
| `PerformZapTool` | false | `sessionId` | **链上执行面**："Execute a previously generated Zap transaction for a session via viem." |
| `ChangeChainTool` | false | `chainID, sessionId` | 会话级状态改写 |
| `ZapCallDataGeneratorTool` | true | `account, recipient, sessionId, type, ...` | 生成 calldata 存进 zap registry |
| `BalanceTool` / `DefiPositionsTool` / `PriceTool` / `WebSearchTool` / `RagOverDocsTool` | true | — | 只读 |

**判据**：`readOnlyHint` 与真实语义不一致（SheluderTool 是写面却标 true），说明 annotations 不能当安全边界；且写面/执行面的入参里没有服务端可自证的归属维度（`userId`、`sessionId` 全由调用方给）。

### ④ 资源与提示词面同样无访问控制
```bash
curl "${A[@]}" -H "Mcp-Session-Id: $SID" -X POST "$H/mcp" \
  -d '{"jsonrpc":"2.0","id":11,"method":"resources/list","params":{}}'
curl "${A[@]}" -H "Mcp-Session-Id: $SID" -X POST "$H/mcp" \
  -d '{"jsonrpc":"2.0","id":12,"method":"resources/read","params":{"uri":"dzap://prompts/system"}}'
curl "${A[@]}" -H "Mcp-Session-Id: $SID" -X POST "$H/mcp" \
  -d '{"jsonrpc":"2.0","id":13,"method":"resources/read","params":{"uri":"dzap://docs/urls"}}'
curl "${A[@]}" -H "Mcp-Session-Id: $SID" -X POST "$H/mcp" \
  -d '{"jsonrpc":"2.0","id":14,"method":"prompts/list","params":{}}'
```
期望：
- `resources/list` 返回三个内部 URI：`dzap://tools/catalog`、`dzap://prompts/system`（描述 "The active system prompt used by DZap."）、`dzap://docs/urls`
- `resources/read dzap://prompts/system` → `200` / 约 8060B，拿到 **DZapGPT 系统提示词全文**（含执行规则、工具编排顺序：`ZapCallDataGeneratorTool` 生成 calldata → `PerformZapTool` 执行）
- `resources/read dzap://docs/urls` → `200` / 约 293B，内部文档 URL 清单（docs.dzap.io/、/sdk/overview、/ai/mcp、/api-reference/config/fetch-supported-providers）
- `prompts/list` → 约 2 个模板：`wallet-overview`、`tool-execution-plan`

**判据**：系统提示词属于服务端内部实现细节，匿名可读即证明 resources/prompts 面完全没做授权。

### ⑤ 活体证明：工具真的会执行，不是只回 schema
```bash
curl "${A[@]}" -H "Mcp-Session-Id: $SID" -X POST "$H/mcp" \
  -d '{"jsonrpc":"2.0","id":20,"method":"tools/call","params":{"name":"GetAllSchedulesTool","arguments":{}}}' -o sched.sse
```
期望 `200` / 约 8272B，`data: {"result":{"content":[{"type":"text","text":"[{\"id\":\"...\",\"user_id\":\"user\",\"chain\":\"Ethereum\",\"action\":\"buy\",\"data\":\"{\\\"symbol\\\":\\\"TON\\\"}\",\"status\":\"done\"...`

**判据**：返回的是真实生产数据而非空模板，证明工具执行面对匿名调用者完全开放。
（这条读面与同主机的 `GET /schedules/:userId` 互为印证，见知识库条目 `dzap-ais-schedules-userid-zeroauth-idor`。）

## 2) 为什么这是独立的访问控制缺陷，不是"设计如此"
1. **协议层无任何身份**：initialize 不查 Origin / Referer / Authorization，session 由服务端无条件签发；无 session 时的 400 证明它不是"完全不设防"，而是把唯一的门槛设成了自助领取。
2. **工具域越界**：`SheluderTool` 的 `userId` 是调用方自由传入的任意字符串，服务端不自证归属；`PerformZapTool` 只需 `sessionId` 就能"via viem 执行 Zap 交易"，没有"该 session 属于调用者"的校验路径。
3. **同服务旁证**：同主机 `GET /schedules/:userId` 亦已证零鉴权（跨用户读），说明 `@dzapio/ai` 这个服务整体缺一个鉴权层，而不是某个路由漏配。

## 3) 验证边界（复用时照做，别越线）
- **只调 `readOnlyHint=true` 且 `required=[]` 的工具**（本例仅 `GetAllSchedulesTool`）。
- **不要调** `PerformZapTool` / `ChangeChainTool`（真实发交易）、`SheluderTool`（写生产表，且误标只读最容易被顺手调）。
- 不要复用第三方抓到的 `Mcp-Session-Id`：既混淆归属，也可能踩到他人已生成的 zap 会话。
- 不要投递凭据，不要做批量枚举。

## 4) 常见失败原因
| 现象 | 原因 |
|---|---|
| `406 Not Acceptable` / 无 SSE 帧 | 缺 `Accept: application/json, text/event-stream` |
| `000` / TLS EOF / 响应体被改写 | 走了代理，必须 `--noproxy '*'` |
| `400 No valid MCP session found` | 没带 `Mcp-Session-Id`，或把 initialize 和后续请求打到了不同边缘实例 |
| `405` | 用了 GET；Streamable HTTP 用 POST（SSE 是响应体形式） |
| `tools/list` 返回工具数变少 | 服务版本升级/工具下线，先重新 `initialize` 拿 `serverInfo.version` 对比（本例 1.0.0 / 21 个） |

## 5) 证伪条件
- 去掉 `Mcp-Session-Id` 后任一 `tools/call` 仍返回 200 结果 → "session 是唯一门槛"判断为错；
- 带任意伪造 `Authorization` 时行为发生变化（如要求 token / 400）→ "零鉴权"判断为错；
- `resources/read dzap://prompts/system` 返回 401/403 或空 → resources 面无缺陷。