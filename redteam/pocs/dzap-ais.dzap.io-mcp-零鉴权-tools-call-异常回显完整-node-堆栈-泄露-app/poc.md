# DZap ais.dzap.io /mcp 工具异常回显完整 Node 堆栈（路径/依赖结构泄露）

## 0. 结论一句话
匿名调用 `tools/call` 时，工具内部异常被原样透传：`result.content[0].text` 里是**带 `at` 帧的完整 Node.js 堆栈**，
逐字包含容器内绝对路径 `/app/dist/src/**` 与 `/app/node_modules/**`。HTTP 状态码仍是 200，只是 `isError=true`。

## 1. 前置条件
- 端点：`POST https://ais.dzap.io/mcp`（MCP Streamable HTTP）
- 指纹：`server: cloudflare`（边缘）+ `x-powered-by: Express` + GCP Cloud Run 回源；`serverInfo={name:dzap-mcp-server, version:1.0.0}`
- 零账号、零 Cookie、零 Authorization、零 api-key
- **必须 `curl --noproxy '*'` 直连**（平台 mitm 代理对该域会 000 / TLS EOF / 改写响应 → 假阴性）
- 头必须含 `Accept: application/json, text/event-stream`；方法必须是 POST
- 只需一次 `initialize` 换 `mcp-session-id`（响应头回显），无需任何凭据

## 2. 复现（两步，均为确定性触发，不需要构造畸形入参）

### 2.1 匿名握手
```bash
H='https://ais.dzap.io'
A=(-sk --noproxy '*' -m 30 -H 'Content-Type: application/json' -H 'Accept: application/json, text/event-stream')
curl "${A[@]}" -D h1.txt -X POST "$H/mcp" -d '{
  "jsonrpc":"2.0","id":1,"method":"initialize",
  "params":{"protocolVersion":"2024-11-05","capabilities":{},
            "clientInfo":{"name":"artex-probe","version":"1.0"}}}'
SID=$(grep -i '^mcp-session-id:' h1.txt | tr -d '\r' | awk '{print $2}')
```
期望：`HTTP/2 200`、`content-type: text/event-stream`、响应头有 `mcp-session-id`。

### 2.2 触发器 A —— RagOverDocsTool（初始化顺序缺陷，必抛）
```bash
curl "${A[@]}" -H "Mcp-Session-Id: $SID" -X POST "$H/mcp" \
 -d '{"jsonrpc":"2.0","id":101,"method":"tools/call","params":{"name":"RagOverDocsTool","arguments":{"query":"dzap api authentication"}}}' -o r1.sse
```
回显（原文节选，HTTP 200 / 980B / t=0.165s）：
```
Error: Retrieval not initialized. Call initRetrieval() first.
    at retrieve (/app/dist/src/Embedding/retrieve.js:21:15)
    at Object.execute (/app/dist/src/tools/goatTools/RagOverDocsTool.js:17:54)
    at SDKTool.execute (/app/dist/src/tools/sdktools/SDKTool.js:55:50)
    at SKDToolsRegistry.executeToolByName (/app/dist/src/tools/sdktools/SDKToolsRegistry.js:50:21)
    at DZapSDK.executeTool (/app/dist/src/sdk/DZapSDK.js:161:27)
    at /app/dist/src/mcp/tools.js:72:38
    at McpServer.executeToolHandler (/app/node_modules/@modelcontextprotocol/sdk/dist/cjs/server/mcp.js:236:42)
    at async wrappedHandler (/app/node_modules/@modelcontextprotocol/sdk/dist/cjs/server/index.js:128:32)
```

### 2.3 触发器 B —— TrendingNewsTool（下游 403 → axios 抛错）
```bash
curl "${A[@]}" -H "Mcp-Session-Id: $SID" -X POST "$H/mcp" \
 -d '{"jsonrpc":"2.0","id":304,"method":"tools/call","params":{"name":"TrendingNewsTool","arguments":{"tokens":"BTC,ETH"}}}' -o r2.sse
```
回显（HTTP 200 / 1369B / t=0.332s）：
```
AxiosError: Request failed with status code 403
    at settle (/app/node_modules/axios/dist/node/axios.cjs:2151:12)
    at Axios.request (/app/node_modules/axios/dist/node/axios.cjs:4796:41)
    at async ApiHandler.handleRequest (/app/dist/src/helper/ApiHandler.js:67:34)
    at async Trending.getTrendingNews (/app/dist/src/tools/trending.js:17:26)
    at async Object.execute (/app/dist/src/tools/goatTools/TrendingNewsTool.js:17:24)
```

## 3. 判据（三条同时成立才算命中）
1. HTTP 200 + `content-type: text/event-stream`，SSE 帧内 `result.isError` 为 `true`；
2. `result.content[0].type == "text"`，text 中出现 `\n    at ` 帧且路径为容器内绝对路径（`/app/dist/...` 或 `/app/node_modules/...`）；
3. **至少两个不同工具**产出的路径集合有交集 → 证明是真实部署结构，而不是某个工具里硬编码的错误字符串。

一键提取：
```bash
grep -oE '/app/[A-Za-z0-9_./-]+\.js:[0-9]+:[0-9]+' r1.sse r2.sse | sort -u
```

## 4. 泄露了什么（以及为什么值得记）
| 泄露项 | 实例 | 后续用途 |
|---|---|---|
| 部署绝对路径 + 构建形态 | `/app/dist/src/...` | 确认 TS→dist 编译、无 source map 暴露；容器工作目录固定为 `/app` |
| 内部模块树 | `Embedding/retrieve.js`、`tools/goatTools/*`、`tools/sdktools/*`、`sdk/DZapSDK.js`、`mcp/tools.js`、`helper/ApiHandler.js`、`tools/trending.js` | 直接指出"哪个文件负责什么"：`SDKTool.execute → SDKToolsRegistry.executeToolByName → DZapSDK.executeTool` 是统一工具分发链，`mcp/tools.js:72` 是 MCP 侧入口。后续审计鉴权/输入校验就照这条链读 |
| 内部初始化契约 | `retrieve()` 依赖 `initRetrieval()`，而后者从未被执行 | 这是真实功能缺陷（RAG 面整体不可用），也说明服务启动编排不完整 |
| 依赖树与路径布局 | `node_modules/@modelcontextprotocol/sdk/dist/cjs/server/{mcp,index}.js`、`node_modules/axios/dist/node/axios.cjs` | 可用文件布局反推 SDK 主版本区间与依赖种类（此处只记包与布局，**不推断具体版本号**，避免编造） |
| 外部集成存在失败态 | TrendingNewsTool 上游 403 | 提示存在需 key/referer 的第三方新闻接口，是后续 SSRF/密钥硬编码方向的线索 |

**不变的部分（同样重要）**：对响应体做 `0x[0-9a-f]{64}` / `AKIA` / `private_key` / `client_email` 正则扫描零命中，无凭据、无内网主机名、无 `*.run.app`、无 DB 连接串 → 因此定级 **low**（纯结构泄露，不构成直接接管）。

## 5. 通用化打法（换任何 MCP / Express+JSON-RPC 目标照做）
1. `POST /mcp` + `initialize`（无凭据）→ 从响应头取 `mcp-session-id`；
2. `tools/list` → 拿真实工具名（**不要抄旧名字**，版本升级会变）；
3. 逐个 `tools/call`，先发 `{}` 空参，再发类型错配参（期望数组给字符串、期望字符串给对象），逐个读 `content[].text`；
4. grep 特征：`at .*\.js:\d+:\d+`、`/app/`、`node_modules`、`/usr/src/app`、`C:\\app`；
5. 若某个工具虽然报错但错误信息提示"未初始化/未配置"，单独记一笔 —— 那往往是一个可独立复现的功能缺陷。

## 6. 失败 / 证伪
| 现象 | 原因 / 处理 |
|---|---|
| 只有 `Error: xxx`，无 `at` 帧 | 服务端已做 stack 清洗 → 本条不成立，转测其他面 |
| `400 No valid MCP session found` | 漏带 `Mcp-Session-Id`，或 initialize 与后续请求打到不同边缘实例 → 重新 initialize |
| `406` / 无 SSE 帧 | 缺 `Accept: application/json, text/event-stream` |
| `000` / TLS EOF / 响应被改写 | 走了代理，必须 `--noproxy '*'` |
| `405` | 用了 GET；Streamable HTTP 是 POST |
| `tools/list` 工具数变少 | 服务升级 / 工具下线，以当次 `tools/list` 为准 |

## 7. 纪律边界
- 只为触发异常而调参，不投递真实凭据、不构造写面参数；
- `PerformZapTool` / `ChangeChainTool`（链上执行）与 `SheluderTool`（写生产调度表）**一律不碰**，其定义与零鉴权全貌见知识库条目 `dzap-ais-mcp-zeroauth-full-tool-surface`（kb#28654）；
- 本条目与 kb#28656（`/schedules/:userId` IDOR）互为同服务旁证：三者共同说明 `@dzapio/ai` 这个服务整体缺鉴权层与统一错误处理。

## 8. 修复建议（供报告引用）
- MCP 工具执行层统一 catch：对外只返回稳定错误码 + 简短 message，堆栈仅落服务端日志（`isError=true` 但 text 不含帧）；
- 生产构建启用 `--enable-source-maps=false` 并禁止把 `err.stack` 直接拼进响应；
- 为 `/mcp` 增加身份层（至少 API key / OAuth），session 不应由匿名者自助签发。