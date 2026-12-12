# OpenAI Pay Long Link :8790 双鉴权通道判活与凭据派生判负

> 结论先行：这两条只读面**没有限速**（无 429 / 无 `RateLimit-*` / 无 `Retry-After`），但**不要**再用站内代理产物去派生口令 —— 32 组 token + 12 组 Basic 全灭。本条把"哪条路走不通"和"哪条路还没被排除"写清楚，避免下一个人重复消耗。

## 1. 前置

- 目标 `http://<ip>:8790` 明文高位端口可达；`/openapi.json` 可取。
- **零**账号 / 零 Cookie。
- `curl -sS --noproxy '*'` 直连（走 mitm 代理会改写 401 文案与响应头，直接毁掉本条判据）。
- 串行 ≥1.2s。口令类验证遵守 ≤50 次/入口、≤5 分钟，禁字典。

## 2. 第 0 步：确认面与声明（1 发）

```bash
H='http://<ip>:8790'
curl -sS --noproxy '*' -D hdr.txt -o openapi.json -w '%{http_code} %{size_download}\n' "$H/openapi.json"
python3 - <<'EOF'
import json
d=json.load(open('openapi.json')); p=d.get('paths',{})
v={'get','post','put','patch','delete'}
print('title', d['info'].get('title'), d['info'].get('version'))
print('paths', len(p), 'ops', sum(1 for x in p.values() for m in x if m.lower() in v))
print('schemes', list(d.get('components',{}).get('securitySchemes',{})))
print('declared', sorted(k for k,x in p.items() if any('security' in o for o in x.values() if isinstance(o,dict))))
EOF
```

本实例：`OpenAI Pay Long Link 0.1.0`，`paths=54 / ops=56`，`securitySchemes` 仅 `HTTPBasic`，仅 6 个 operation 声明 security。其中**只剩两条只读面**值得打：
`GET /api/pluu-raw/captures`、`GET /api/pluu-raw/jobs`（其余声明 security 的都是 admin 写面，不在本条范围）。

## 3. 第 1 步：双通道分支判活（三发，看文案与响应头）

```bash
# A) 无任何认证头
curl -sS --noproxy '*' -D - "$H/api/pluu-raw/jobs" -o a.txt
#   → 401 / 37B {"detail":"Admin login is required."}   + www-authenticate: Basic

# B) 只加任意非空 X-Admin-Token
curl -sS --noproxy '*' -D - -H 'X-Admin-Token: zz-probe' "$H/api/pluu-raw/jobs" -o b.txt
#   → 401 / 37B {"detail":"Admin token is required."}   且【无】www-authenticate

# C) 只加裸 Basic 头（无凭据）
curl -sS --noproxy '*' -D - -H 'Authorization: Basic' "$H/api/pluu-raw/jobs" -o c.txt
#   → 401 / 30B {"detail":"Not authenticated"}
```

判据：

- A 与 B 的**文案不同** → handler 的两段分支都真实执行，`X-Admin-Token` 是活参数（不是 OpenAPI 里的死参数）。
- B **缺** `WWW-Authenticate` → 走到的是 token 分支，**不是** Basic 分支。
- **关键坑**：只要带非空 `X-Admin-Token`，Basic 凭据会被 token 分支整段吃掉。因此"只投 Basic"的口令验证必须**不**带该头，否则无论口令对错都只会看到 `Admin token is required.`，100% 假阴性。
- 头名要精确：Starlette 对大小写不敏感，但 `admin_token` / `admin-token` 是不同头，不会触发该分支。

## 4. 第 2 步：凭据派生（已判负，勿重复）

已尝试且全部失败（均 401/37B 同一形态，无长度或耗时差）：

| 来源 | 派生量 | 结果 |
|---|---|---|
| `GET /default-proxies.json`（同站，含共享代理口令，8 字符形态） | 12 组 Basic（username/password 交叉） | 全灭 |
| `/api/proxy-success-rates`、`/api/proxy-status` 的可见字段/标识 | 32 组 `X-Admin-Token`（拼接、截断、大小写变体、常见弱值） | 全灭 |
| 常见弱值（`admin`/`test`/`null`/`true`/`1`） | 6 组 | 全灭（见 kb#27762） |

**结论：站内代理配置产物与运行态字段不派生后台凭据，不要再从这条线做组合爆破。**

## 5. 第 3 步：限速与路径归一化（判据用）

```bash
curl -sS --noproxy '*' -D - "$H/api/pluu-raw/captures" -o /dev/null   # 看有无 429/RateLimit-*/Retry-After
curl -sS --noproxy '*' -o /dev/null -w '%{http_code} %{size_download}\n' "$H/api/pluu-raw/jobs/"   # 307
for p in '//api/pluu-raw/jobs' '/API/pluu-raw/jobs' '/api/pluu-raw%2Fjobs' '/api/pluu-raw/jobs;x' '/api/pluu-raw/..;/jobs'; do
  curl -sS --noproxy '*' -o /dev/null -w "$p -> %{http_code} %{size_download}\n" "$H$p"
done
curl -sS --noproxy '*' -X OPTIONS -o /dev/null -w 'OPTIONS %{http_code}\n' "$H/api/pluu-raw/jobs"
curl -sS --noproxy '*' -I -o /dev/null -w 'HEAD %{http_code}\n' "$H/api/pluu-raw/jobs"
```

本实例实测：**无 429、无 `RateLimit-*`、无 `Retry-After`**；37B 响应在长度与耗时上无差异（不能靠时间侧信道判口令对错）。路径归一化：尾斜杠 307、`//`、大小写、`%2F`、`;x`、`..;/` 全部不改变鉴权结果；OPTIONS / HEAD 均 405。→ 不存在"用路径变形跳过鉴权"的旁路。

## 6. 剩余面与边界

- 唯一未排除的是**有界弱口令验证**（≤50 次/入口、≤5 分钟），且必须分别针对两个通道、不能混发（混发会被 token 分支短路）。
- 本轮未取得任何有效凭据、未读到 captures/jobs 内容、未触碰 admin 写面。
- 定级：本条为**判负/边界**情报（negative）。"无速率限制"单独作为一个可用维度记录，但不据此升级为高危 —— 未获得凭据即无法证明可爆破成功。

## 7. 常见失败原因（按此排除）

| 现象 | 原因 / 处置 |
|---|---|
| 一直 `Admin token is required.` | 你带了非空 `X-Admin-Token`；去掉它再投 Basic |
| 一直 `Admin login is required.` + `WWW-Authenticate` | 你在 Basic 分支，但凭据没到 handler；确认 `Authorization: Basic base64(user:pass)` 完整 |
| `Not authenticated`（30B） | 只发了 `Authorization: Basic` 而无 base64 凭据 |
| 文案与本文不一致 | 该实例版本不同或已修；先重采 `/openapi.json` 核对 operation 清单，不要套计数 |
| 401 变 403/空包 | 走了代理；`--noproxy '*'` 复测 |
| 想用 `X-Admin-Token: <空>` 跳过 | 空串等同缺失，落回 Basic 分支 |

## 8. 相关条目

- kb#27762（同目标，FastAPI 可选 header 第二鉴权通道的文案差分判活法；本条在其之上补齐凭据派生判负与限速/路径矩阵）
- kb#27748（同目标 `/openapi.json` 只读路由与运行态）
- kb#27825（同目标 start/upi 写路由族整体漏挂鉴权，属不同利用点，不因本条判负而失效）