# mobile.bitrefill.com /rpc/solana —— 零凭据开放 Solana JSON-RPC 代理

## 0. 结论

`mobile.bitrefill.com` 上的 `/rpc/solana` 是一个 **无任何鉴权的 Solana JSON-RPC 反向代理**：
请求体被原样转发到其上游真实 Solana 主网节点并回吐结果。任何人不需要账号、Cookie、
Authorization 或 API Key，就能无偿复用该站的 RPC 配额；`getVersion` 还会泄露上游节点内核版本。

- 严重度：low（只读到中继面 + 版本信息；写方法未测，按硬边界不触碰）
- 类型：未鉴权服务暴露 / 开放中继（info-expose）

## 1. 前置条件

1. 目标出网可达（Cloudflare 前置，实测 HTTP/2）。
2. 零账号 / 零 Cookie / 零 Authorization / 零 API Key。
3. **必须直连**：`curl --noproxy '*'`。走平台 mitm 代理会改写响应或造成 TLS 中断 → 假阴性。
4. 串行发送，间隔 ≥5~9s（避免 CF 429）。

## 2. 复现命令（bash + curl）

```bash
H='https://mobile.bitrefill.com'
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'
J='Content-Type: application/json'
A='Accept: application/json'

# ① 内核指纹：证明端点可调用，且确实代理到真实 Solana 节点
curl -sS --noproxy '*' --http2 -A "$UA" -H "$J" -H "$A" \
  -w '\n[%{http_code} %{size_download}B]\n' \
  -X POST "$H/rpc/solana" \
  --data '{"jsonrpc":"2.0","id":1,"method":"getVersion","params":[]}'
# → HTTP/2 200 len=82
# {"jsonrpc":"2.0","id":1,"result":{"feature-set":2681577653,"solana-core":"4.4.0"}}

# ② 实时区块高度：排除静态 mock
curl -sS --noproxy '*' --http2 -A "$UA" -H "$J" \
  -X POST "$H/rpc/solana" \
  --data '{"jsonrpc":"2.0","id":2,"method":"getSlot","params":[]}'
# → HTTP/2 200 len=43
# {"jsonrpc":"2.0","id":2,"result":468621579}

# ③ 任意公开账户余额：看 context.slot 是否继续增长（同一活主网节点、上游透传）
curl -sS --noproxy '*' --http2 -A "$UA" -H "$J" \
  -X POST "$H/rpc/solana" \
  --data '{"jsonrpc":"2.0","id":3,"method":"getBalance","params":["11111111111111111111111111111111"]}'
# → HTTP/2 200 len=95
# {"jsonrpc":"2.0","id":3,"result":{"context":{"slot":468621623,"apiVersion":"4.4.0"},"value":1}}
```

## 3. 判据

| # | 现象 | 说明 |
|---|------|------|
| 1 | 200 + 合法 JSON-RPC `result` | 端点存在且被当成 RPC 服务端处理（不是 HTML 网关页） |
| 2 | `getVersion` 返回 `solana-core: 4.4.0` + `feature-set` | 真实 Solana 内核，非自定义假实现 |
| 3 | ② `result=468621579` → ③ `context.slot=468621623`，差 44 且为真实量级即时值 | **真实主网活节点透传**，排除静态 mock |
| 4 | 响应头 `server: cloudflare` + `cf-cache-status: DYNAMIC` | 排除边缘缓存伪造的响应 |
| 5 | 全程无 Cookie / Authorization 仍 200 | 确认零凭据开放 |

**证伪条件**：若 slot 为固定值 / 两次请求不变 / 明显不是主网量级，则说明是本地 mock 或桩服务，
不得判为真实代理。

## 4. 失败时的常见原因

- **403 / 404 / 000**：路径名不同，或该子域未挂该链接；先确认 Host 与路径拼写，再考虑同族
  `/rpc/<chain>` 命名（未在本条验证，仅枚举方向）。
- **4xx + JSON-RPC error（如 -32001 / -32401）**：上游要求 API key / 鉴权，不成立。
- **固定 slot**：静态 mock，不算代理。
- **Cloudflare 429 / "Just a moment"**：降频到 ≥10s 重试，别换 IP 硬顶。
- **响应被改写 / TLS 中断**：走了平台 mitm 代理，改 `--noproxy '*'` 或
  `requests(trust_env=False)`。

## 5. 边界

- 只发只读方法：`getVersion` / `getSlot` / `getBalance` / `getAccountInfo` / `getTransaction` 等。
- **不要**发送 `sendTransaction` / `requestAirdrop` / 任何写链方法；也不要拿它做压测消耗上游配额。
- 本条只证实「未鉴权的只读链上中继 + 版本泄露」，不涉及任何订单/礼品卡/支付链路。

## 6. 原始证据

- 执行机目录：`/root/artex/data/tasks/165/i117025`，脚本 `p_rpc.py`（内部为 curl --noproxy '*' --http2，间隔 9s）。
- 报文原件：`out/b_40_rpc_getVersion.bin`、`out/b_41_rpc_getSlot.bin`、`out/b_42_rpc_getBalance.bin`。
- 未采集到该端点的 HTTP 流量快照（traffic_search 返回无匹配），以落盘报文与命令输出为证据。