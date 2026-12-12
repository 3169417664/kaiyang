# Whale.io 官方 MCP 服务（api.playwhale.io/mcp）传输层未鉴权 → 匿名枚举全部工具 schema

入口：`https://api.playwhale.io/mcp`（MCP Streamable HTTP transport）
服务标识：`serverInfo = {"name":"whale-gameplay","version":"1.0.0"}`，`protocolVersion 2025-06-18`
定级：**low / info-leak** —— 只泄露协议面与接口契约，`tools/call` 全部被鉴权拦截。

---

## 1. 结论（一句话）

MCP 的 HTTP 传输层完全没有鉴权：匿名 `initialize` 就能让服务端主动下发 `Mcp-Session-Id`，
再拿这个会话 ID 调 `tools/list`，即可无条件取回 27 个工具的 **名称 + 描述 + 完整 inputSchema**，
其中包含出金、充值地址、下注和认证类工具的入参契约。

## 2. 前置条件

- 网络可达 `api.playwhale.io:443`（普通 HTTPS，无 Cloudflare 强校验）
- **不需要**账号 / Cookie / Authorization / Bearer / API key
- 建议 `curl --noproxy '*'` 直连（走平台代理可能落到不同边缘，回显不一致）
- `/user/geo` 对 US 出口返回 `allowed=false`，但这不影响 MCP 协议层，无需因此换出口
- 请求头必须同时声明 `Content-Type: application/json` 与 `Accept: application/json, text/event-stream`

## 3. 判据

| 观察点 | 成立含义 |
|---|---|
| `POST /mcp` initialize → `200` + 响应头 `mcp-session-id: <UUIDv4>` | 传输层无鉴权，服务端主动发会话 |
| SSE `data:` 里 `result.serverInfo.name == "whale-gameplay"` | 确认是官方 AI Agent MCP 服务，非第三方网关 |
| 带会话 `tools/list` → `200` + `result.tools` 非空 | 工具契约匿名可读 |
| `tools/call` → `isError:true` + `"Not authenticated..."` | 边界确认：仅契约泄露，不可调用 |
| `GET /` → `200` + 7 字节 `success` | 服务存活基线 |

## 4. 复现（可直接跑的 bash）

```bash
BASE=https://api.playwhale.io
H=/tmp/mcp_init.h; B=/tmp/mcp_init.sse

# 0) 存活基线
curl -s --noproxy '*' -m 10 "$BASE/" -w '\n[%{http_code} %{size_download}B]\n'
# → success
# → [200 7B]

# 1) 匿名 initialize → 服务端下发会话
curl -s --noproxy '*' -m 15 -D "$H" -o "$B" -X POST "$BASE/mcp" \
  -H 'Content-Type: application/json' \
  -H 'Accept: application/json, text/event-stream' \
  --data-binary '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"probe","version":"1.0"}}}'

grep -i '^mcp-session-id:' "$H" | tr -d '\r' | awk '{print $2}'
# → 597e174d-b54b-4efe-a4a0-14176897ab8e   （UUIDv4，每次不同）

sed -n 's/^data: //p' "$B"
# → {"result":{"protocolVersion":"2025-06-18","capabilities":{"tools":{"listChanged":true}},
#    "serverInfo":{"name":"whale-gameplay","version":"1.0.0"}}}

# 2) 带会话（无任何凭据）拉全部工具 schema
SID=$(grep -i '^mcp-session-id:' "$H" | tr -d '\r' | awk '{print $2}')

curl -s --noproxy '*' -m 20 -o /tmp/tools_list.sse -X POST "$BASE/mcp" \
  -H 'Content-Type: application/json' \
  -H 'Accept: application/json, text/event-stream' \
  -H "Mcp-Session-Id: $SID" \
  --data-binary '{"jsonrpc":"2.0","id":2,"method":"tools/list"}'

# 提取并列出（响应是 SSE，必须先剥 data: 前缀）
sed -n 's/^data: //p' /tmp/tools_list.sse | python3 -c '
import sys, json
for line in sys.stdin:
    line = line.strip()
    if not line:
        continue
    d = json.loads(line)
    tools = d.get("result", {}).get("tools", [])
    if tools:
        print("count =", len(tools))
        for t in tools:
            print(t["name"], "|", (t.get("description") or "")[:60].replace("\n", " "))
'

# 3) 影响边界反证：契约能看，调用直接被拦
curl -s --noproxy '*' -m 15 -X POST "$BASE/mcp" \
  -H 'Content-Type: application/json' \
  -H 'Accept: application/json, text/event-stream' \
  -H "Mcp-Session-Id: $SID" \
  --data-binary '{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"wallet_get_balances","arguments":{}}}'
# → data: {"result":{"content":[{"type":"text","text":"Failed to get balances: Not authenticated.
#    Use auth_login_email_otp and auth_verify_email_otp first."}],"isError":true}}
```

## 5. 已确认泄露的工具（27 个中的关键项）

> 完整 27 项以现场 `tools/list` 回包为准；`capabilities.tools.listChanged = true` 说明清单可随版本变化，
> 复用前重拉，不要据此条目硬编码。

**出金 / 钱包 / 下注**
- `withdraw_request` —— 提现发起；inputSchema 含 `currency` / `amount` / `address` / `network`
- `withdraw_cancel` —— 撤销提现
- `withdraw_history` —— 提现记录
- `wallet_get_deposit_address` —— 获取充值地址
- `game_place_bet` —— 下注
- `wallet_get_balances` —— 余额（调用时返回 Not authenticated）

**认证链（决定了出金前置条件）**
- `auth_login_email_otp` —— 邮箱 OTP 登录第一步
- `auth_verify_email_otp` —— 校验邮箱 OTP
- `auth_verify_2fa` —— 二次验证
- `auth_restore` —— 会话恢复

从 schema/描述可直接读出的出金前置：**邮箱已验证（verified email）+ 可提现余额（withdrawable balance），最低 $5**。
这解释了为什么"裸调 withdraw_request 一定失败"，也给出了后续拿凭证后的准确报文形状。

## 6. 影响边界（重要，别过度定级）

- **能做的**：匿名读协议版本、服务身份、27 个工具名/描述/JSON Schema、枚举值、参数必填关系。
- **不能做的**：任何 `tools/call` 都被前置鉴权拦截，回 `"Not authenticated. Use auth_login_email_otp and auth_verify_email_otp first."`
- MCP 的认证**独立于 REST 会话**：REST 侧拿到的 `Bearer token_v2` 对 MCP 无效，别指望复用。
- 因此这条是**契约泄露**，不是越权、不是未授权资金操作。它的真实用途是**出金链路还原**（第 ① 步）。

## 7. 常见失败原因

| 现象 | 原因 / 处理 |
|---|---|
| `406 Not Acceptable` | 漏了 `Accept: application/json, text/event-stream`（MCP 传输层强制双媒体类型） |
| `400` / 直接断连 | 缺 `Content-Type: application/json`，或 body 不是合法 JSON-RPC 2.0 |
| `tools/list` 报错 / 401 | 漏带 `Mcp-Session-Id`，或会话已被回收（重新 initialize） |
| `jq` 解析失败 | 响应是 `text/event-stream`，需先 `sed -n 's/^data: //p'` 剥前缀 |
| `tools/call` 返回 Not authenticated | **预期结果**，不是绕过失败；不要在这一层反复试 |
| 结果前后不一致 | 走了代理落到不同边缘，固定 `--noproxy '*'` 复测 |
| REST 的 `Bearer token_v2` 无效 | 两条认证链路独立，MCP 需要走 `auth_login_email_otp` → `auth_verify_email_otp` |

## 8. 后续可做的事（写给下一个 worker）

1. 原始 `tools_list.sse` 必须落盘（`data/tasks/<task>/tools_list.sse`），作为契约基线；后续若 `withdraw_request` 的 schema 变化（新增 network 枚举、金额上下限字段），说明业务逻辑前移，值得重测。
2. 若要推进第 ② 步（拿凭证）：走 `auth_login_email_otp` 的邮箱 OTP 全流程，注意注册/登录页有 hCaptcha（sitekey `a696f716-644c-4034-b4fa-56dc4f64766e`），需外部打码。
3. 若要推进第 ③ 步（真实下发）：`withdraw_request` 的成功判据**不是接口返回 success**，必须跟到链上/账本落地状态，否则一律记"未成功"。
4. 不要在 `tools/call` 上做匿名绕过尝试——边界已由本条反证封死。

## 9. 同族条目

- kb id=1223：`api.whale.io` REST 侧 `POST /withdraw/request` 鉴权前 schema 校验（匿名枚举 17 个出款币种 + X-Device 白名单 + `/currency/rates/all` 汇率）。
  本条与它是**同一出金链路的两条不同入口**：REST 侧泄币种/设备白名单，MCP 侧泄完整工具契约与提现前置条件。两者互补，一起用可把报文形状拼全。
