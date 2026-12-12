# 客服工单通知邮件 magic link = 30 天全账户 bearer（NexusOps 门户）

## 适用面
客服/工单门户为 NexusOps 风格：前端 token key 为 `nexus_portal_token`，API 全走 `/api/public/*` + `Authorization: Bearer <JWT>`，通知邮件由 `noreply@notice.<domain>` 发出。同族宿主（chat / support / monday 等子域）常共用同一后端与同一 token 体系。

不在本条目范围：门户若把邮箱 magic link 做成一次性、分钟级、且 `aud=ticket` / `scope=ticket:<uuid>` → 不属于本问题（用第 1 步即可排除）。

## 前置条件
1. 一个自控收件邮箱。
2. 用它匿名提交一张自控工单。注意 `POST /api/public/tickets` 常带 Turnstile 人机门（返回 400 `Turnstile token required`），需真实浏览器铸 token 后提交，或人工提交。
3. 收到官方工单通知邮件，正文里的链接形如：
   `https://<portal>/en_US/tickets?token=<JWT>`
4. **不需要登录、不需要 Cookie**：只要拿到邮件里的 JWT，curl 即可复现。

## Step 1 — 离线判定 token 类型（5 秒，零请求）
```bash
python3 - "$TOKEN" <<'PY'
import sys, base64, json
p = sys.argv[1].split('.')[1]
p += '=' * (-len(p) % 4)
c = json.loads(base64.urlsafe_b64decode(p))
print(json.dumps(c, indent=1))
print("lifetime_s =", c.get("exp", 0) - c.get("iat", 0))
PY
```
判据：
- `aud=customer`（会话级），而不是 `aud=ticket`；
- `exp - iat = 2592000`（30 天），而不是几分钟/几小时；
- `sub` 为客户 UUID。
三项都命中 → 这就是"全账户会话 bearer"，继续下面的动态验证。

## Step 2 — 核心判据：token 能否脱离单工单工作
```bash
A='<邮件 magic link 里的 JWT>'
H='https://support.<domain>'

# 列出该客户全部工单（单工单链接本不该有列表能力）
curl -sS -H "Authorization: Bearer $A" "$H/api/public/tickets"
```
成立判据：`200` + 工单数组，条数 ≥2（本例 6 张，含 `id` / `ref_id` / 状态）。能从"一张工单的邮件链接"列出全部工单，越权面即成立。

```bash
# 读详情：注意 created_ip / visitor_fingerprint / email / replies[]
curl -sS -H "Authorization: Bearer $A" \
  "$H/api/public/tickets/<本工单 UUID>"
```
成立判据：`200`，`ticket` 内含 `email`、`created_ip`、`visitor_fingerprint`，`replies[]` 含全部历史与附件元数据。这类客户端 IP / 设备指纹字段不应下发给"打开邮件链接的人"。

## Step 3 — 阴性对照（必须做，决定定性）
```bash
# 他客户的工单 UUID
curl -sS -o /dev/null -w '%{http_code}\n' -H "Authorization: Bearer $A" \
  "$H/api/public/tickets/<他客户 UUID>"
# 匿名
curl -sS -o /dev/null -w '%{http_code}\n' "$H/api/public/tickets/<本工单 UUID>"
```
期望：前者 `404`、后者 `401`。
- `404` 证明隔离边界是 **customer**，不是 ticket → 定性为"客户级授权范围过大"，不是跨客户越权。
- 若前者 `200` 且内容属于其他客户 → 升级为跨租户越权，另立条目、提升 severity。

## Step 4 — 写能力
```bash
curl -sS -H "Authorization: Bearer $A" -H 'Content-Type: application/json' \
  -X POST "$H/api/public/tickets/<本工单 UUID>/reply" \
  -d '{"content":"magic-link write probe (self-controlled)"}'
# → 200 {"success":true}
```
随后回读详情，`replies` 条数 +1、`created_at` 为当前时间，即为持久化写入成立。
（不同门户字段名可能为 `body` / `message`；`Content-Type` 必须 json，否则常见 400/422。）

## Step 5 — 滚动续签（为什么"一张旧邮件"能长期有效）
```bash
curl -sS -H "Authorization: Bearer $A" "$H/api/public/config"
# → {"auth_customer":{"token":"<新 JWT，iat=now, exp=now+30d>"}}
```
连续两次调用可见 `iat` 递增。结论：只要手里留有一枚 token，就能无限次换签新的 30 天会话，滥用窗口不受原始邮件时间限制，直到客户主动登出。

## Step 6 — 客户端持久化（加重因素）
用 Chromium（持久化 user_data_dir）打开：
`https://<portal>/en_US/tickets?token=<JWT>`
观察/取证：
```js
location.href                                   // 地址栏 token 已被前端清除
sessionStorage['nexus_portal_token']            // = URL 原 token
localStorage['nexus_portal_token']              // = 换签后的 30 天 token
document.cookie                                 // 空（无 Set-Cookie）
```
关闭浏览器，用同一 profile 访问 `/en_US/tickets`（URL 不带 token）→ 仍正常列工单（免链登录持久）。

落盘取证：
```bash
strings '<profile>/Default/Local Storage/leveldb/000003.log' | grep -A2 nexus_portal_token
# 可见 "nexus_portal_token" 与 "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9..." 明文
```
即：任何能读用户 profile 的本地进程、同步盘、备份、取证镜像都能取走这枚 30 天会话。
（若 strings 找不到，先正常打开一次列表页触发写入、再完全退出浏览器重试；leveldb 也有压缩/轮转，必要时看同目录其他 log/SST。）

## Step 7 — 缓解与边界（如实记录，别夸大）
- 响应头 `referrer-policy: no-referrer`；无 `Set-Cookie`；第三方资源（CDN、图片）请求的 `Referer` 为 None 且 URL 不含 token → **无第三方外发**（用 Playwright `page.route` 拦截第三方请求只记录不回连即可证）。
- `POST /api/public/logout` 带任一 token → `200` 后该客户全部 token（含其他邮件链接）一律 `401` → **客户级吊销**，滥用窗口受"客户主动登出"约束。
- 因此真实风险叙述：邮件被转发 / 归档到共享邮箱 / 被邮件安全扫描器抓取链接（扫描器会主动访问 URL）→ 持有者在 30 天内获得该客户全部支持历史（含登录与回复 IP、设备指纹）并可冒充客户回复，且可持续续期。

## 常见失败原因
| 现象 | 原因 |
|---|---|
| `401` | token 已过期 / 该客户执行过 logout（客户级吊销）/ 请求没带 `Authorization` 头 |
| `404` 详情 | 用了其他客户的 UUID（隔离正常），或该 UUID 已删除 |
| `400 Turnstile token required` | 在建单接口，不在读取链路上；与验证无关 |
| 列表页空白 | 前端 key 不是 `nexus_portal_token`，从首页 JS bundle 里 grep `getItem(` 确认真实 key |
| localStorage 无值 | 只访问了详情页未触发换签；先访问 `/api/public/config` 或列表页 |
| 走代理后假阴性 | 平台记录代理可能改写/剥离响应；关键判据用 `curl --noproxy '*'` 直连复核 |

## 修复建议
1. 邮件 magic link 使用一次性、分钟级 TTL、`aud=ticket` + `scope=ticket:<uuid>` 的只读凭证，不得等价于客户会话。
2. 全账户会话只能由正式登录流程（`/api/public/login` + OTP）签发。
3. `/api/public/config` 不得在 ticket-scoped token 下换发全账户 token（禁止会话升级）。
4. 前端不把会话 token 落 localStorage：改内存 + 短时 + HttpOnly Secure Cookie。