# tg-game-api 写端点 remark 内的 NUL 字符导致服务端处理阻塞（稳定 504 / 60s 悬挂）

> 同族第三条实例（同后端、同"未捕获异常/阻塞"根因家族）：
> - kb#756（原 finding#741 / #1071）：**数值**参数越界 → 0 字节返回、连接不关闭。
>   类 A = `limit` 在 (1,100) 内的非整数浮点；类 B = `gameId` ≥2^63。
> - **本条（finding#1188）**：**字符串里的 NUL（\u0000）** → 60s 后由 nginx 判 504。
>   触发面、现象与修复口径都不同：本条应在 schema 层拒绝/剥离 `\u0000`，并把写库路径统一 try/catch 转 400。

## 一句话

`POST /api/games/pg-stutter-feedback` 的 `remark` 传入 NUL 字符（JSON 转义 `\u0000` 与原始 0x00 两种形态同效）时，
服务端处理链断裂、不返回任何字节，连接挂满 **60s** 后由 **nginx** 返回
`504 Gateway Time-out`；同批 `\u0001` / CRLF 对照均 `200 / 0.36s`，唯一的差异是 NUL 这一个字符。

## 前置条件

- 任意一个可登录的普通账号 **Bearer JWT**（平台开放注册，零成本；本轮用 uid=20066）。
- 直连 443（`--noproxy '*'` / `trust_env=False`），**客户端超时必须 ≥70s**：
  60s 是 nginx 自身超时阈值，短超时只能看到 read timeout，看不到 504。
- 串行间隔 ≥1.5s。

## 复现步骤

### 0) 基线（先证明通道与身份有效）

```bash
T='<自有账号JWT>'; API=https://api.kyyl.top
curl -s --noproxy '*' -m 20 -X POST "$API/api/games/pg-stutter-feedback" \
  -H "Authorization: Bearer $T" -H 'Content-Type: application/json' \
  -d '{"gameId":3602,"issueType":"other","remark":"abcdefgh"}' \
  -w '\n[%{http_code} %{size_download}B %{time_total}s]\n'
# 期望 HTTP/1.1 200 OK / 34B / ~0.36s
# {"success":true,"data":{"id":<N>}}
```

### 1) 触发（核心一发）

```bash
curl -s --noproxy '*' -m 70 -X POST "$API/api/games/pg-stutter-feedback" \
  -H "Authorization: Bearer $T" -H 'Content-Type: application/json' \
  -d '{"gameId":3602,"issueType":"other","remark":"ab\u0000cd"}' \
  -w '\n[%{http_code} %{size_download}B %{time_total}s]\n'
# 期望：~60.3s 后
# HTTP/1.1 504 Gateway Time-out / Server: nginx / Content-Length: 562 / 总 929B / ~60.4s
```

两种形态同效：JSON 转义 `"ab\u0000cd"` 与 JSON 序列化后的**原始 0x00 字节**（`"ab\x00cd"`）。
用原始 TLS socket 更便于观察（`Connection: close` + `settimeout(70)`）。

### 2) 阴性对照（同批、同端点、同凭据，只改 remark）

| remark | 期望 | 作用 |
|---|---|---|
| `"abcdefgh"` | 200 / 34B / 0.36s | 排除"服务端本来就慢" |
| `"a\u0001b"` | 200 / 527B / 0.36s | 排除"所有控制字符都挂" |
| `"a\r\nb"` | 200 / 527B / 0.36s | 排除 CRLF |
| `"ab\u0000cd"` | **60s 后 504 / 562B** | 阳性 |

⇒ 触发面收敛到 **NUL 单一字符**，不是通用慢、不是维护、不是凭据失效。

### 3) 触达门槛（极低）

```bash
# 匿名
curl -s -m 20 -X POST "$API/api/games/pg-stutter-feedback" \
  -H 'Content-Type: application/json' -d '{"gameId":3602,"issueType":"other","remark":"a\u0000b"}'
# 期望 401 / 77B {"code":"UNAUTHORIZED","message":"Missing session"} —— 被鉴权层先拦，NUL 不生效

# 带任意有效账号 Bearer：最小可落库体只需 {gameId:整数, issueType:枚举}
# remark 为可选自由文本，长度上限 2000 字符（2000 → 200/1.23s；2001 → 400 VALIDATION_ERROR）
```

⇒ 任意一名注册用户即可复现，无需任何特权。

## 判据表

| 响应 | 语义 |
|---|---|
| 60s 后 `504 Gateway Time-out`，`Server: nginx`，562B 错误页 | **成立** |
| 200 / 34B `{"success":true,...}` | 该 remark 未被 NUL 污染（对照） |
| 401 / 77B `Missing session` | 鉴权层先拦，NUL 根本没到业务代码（先拿 token） |
| 400 `VALIDATION_ERROR` | remark 超长（>2000）或被前置 schema 拦；看是不是长度问题 |
| 客户端 30s 就 timeout 且无任何响应 | 超时设太短，看不到 nginx 的 504；改 ≥70s 重试 |
| 直接 500 / 400 | 目标已修复（NUL 被过滤或写路径已包 try/catch） |

## 失败常见原因

1. **超时太短**（<65s）：只能看到 `ReadTimeout`，误判为"网络问题"。这个案例的特征现象就是 60s 后由 nginx 出 504。
2. **没有有效 Bearer**：401 会掩盖一切，先跑基线拿 200/34B 再上 NUL。
3. **走了会缓冲的代理**：必须直连；否则 60s 悬挂可能被代理先掐断，看不到 504。
4. **remark 超 2000 字符**：会先落 400 VALIDATION_ERROR，别把长度问题当 NUL 问题。
5. **在 JSON 里手写 `\\u0000`（双反斜杠）**：那是字面量反斜杠+u0000 六个字符，不触发。必须是一个转义 `\u0000`
   或真实 0x00 字节。

## 影响与边界（诚实标注，别升级）

- 每次触发在服务端占用一条连接/一个处理流程约 60s 才由 nginx 放弃；**实测未观测到服务整体降级**：
  同窗口 `/api/me` 200/1.64s、`/api/wallet/ledger` 200/1.18s、`/api/wallet/deposits` 200/1.07s 全部正常。
- **未观测到任何数据副作用**：该 NUL 请求未产生 feedback 记录（id 序列 253 后直接跳到 254），
  `GET /api/me` 的 `balanceCents="0"` / `version=0`、`ledger items=[]` 全程零变化。
- 未做并发规模验证 ⇒ 定级 **low**，不定 medium/high。
- 与 kb#756 同族但独立：本条是**写端点（POST）上的第三个实例**，触发载荷是**字符串里的 NUL**而非数值越界。

## 修复面

- `remark` 在 schema 层拒绝/剥离 `\u0000`（如 `refine(s => !s.includes('\u0000'))`，或按 UTF-8 可打印字符过滤）。
- 写库路径统一 `try/catch` → 400，避免任何异常导致响应链断裂。
- nginx 侧对写端点设置更短的 `proxy_read_timeout`，把 60s 悬挂压到秒级。

## 溯源

2026-11-10 02:40–02:56Z，验证机 python3 3.14.4 原始 TLS socket（ssl + `Connection: close`）直连
https://api.kyyl.top:443，身份为自有账号 uid=20066 的 HS256 JWT；全程串行 ≥1.55s、未走代理、未访问第三方。
产物：`p5_fields.json`、`p6_ctrl.json`（`i53284/`）；NUL 检出后的 3 次复核脚本因预算耗尽中断，
故复现次数按已完成的 **2/2** 计。