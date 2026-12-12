# Signals Gateway /auth/login-auth 登录限速变体绕过

## 1. 目标指纹
- 产品：Meta Signals Gateway / Conversions API Gateway 自托管控制台（Vert.x + React，前置 AWS ALB → ECS）
- 登录接口：`POST /auth/login-auth`，`Content-Type: application/json`，body `{"username":"...","password":"..."}`
- 相关路由：`GET /hub` → 302 `/auth/login/?redirect_uri=%2Fhub`，Set-Cookie `XSRF-TOKEN`（SameSite=Strict）+ `vertx-web.session`
- 判定：`/auth/login-auth` 失败回显固定为
  `{"message":"The email or password you entered was incorrect. Please try again."}`（len=80）

## 2. 前置条件
1. 无需任何凭据，未认证可发。
2. 能解析目标域名；本环境无 DNS 时用 `curl --resolve <host>:443:<源站IP>`，Host/SNI 保持真实域名（不要改成 IP）。
3. 请求间隔 ≥3s（3.5s 稳定），目的是不把真实账号打进锁、不惊动风控。
4. 用一次性/不存在账号做阈值探测，避免污染真实账号的计数。

## 3. 限速行为（实测基线）
| 发次 | 结果 |
|---|---|
| 第 1–5 发（同一字面串） | `HTTP/1.1 401`，len=80，md5=aa7d369c4c0447c3f25e2f8d4232a051 |
| 第 6 发 | `HTTP/1.1 429`，len=69，`{"message":"Too many login attempts. Please try again in 5 minutes."}`，**无 Retry-After 头** |

=> 配额 = 同一键 5 次失败 / 5 分钟。

## 4. 计数键是什么（三条对照）
1. **大小写不归一**：原串进 429 后，发 `Zzrl-B7Q2@Example.Invalid`（仅改大小写）→ 401，且该变体连续 5 发全 401，未在 5 发内触发 429 ⇒ 大小写变体拥有独立配额。
2. **有 trim、无其它归一**：前导空格 `" zzrl-b7q2@example.invalid"` 与尾随空格变体均返回 429 ⇒ 服务端先 trim 再取键，空白折叠回原串。
3. **不按出口 IP**：源 IP 已累计 6 次失败后，用另一个新账号并发 2 发仍均 401 ⇒ 计数维度是用户名，不是 IP。

结论：限速键 = `trim(username)` 的**字面字符串**，未做 lowercase / 域名尾点归一 / plus 子地址归一 / Unicode 同形归一。

## 5. 复现
```bash
H=vault.money.com
IP=<源站IP>
U='zzrl-b7q2@example.invalid'
P='Baseline#2026x'

post(){ curl -sk --noproxy '*' --resolve $H:443:$IP \
  https://$H/auth/login-auth \
  -H 'Content-Type: application/json' \
  --data "{\"username\":\"$1\",\"password\":\"$P\"}" \
  -o /dev/null -w '%{http_code} '; }

# ① 基线：5 发 401，第 6 发 429
for i in 1 2 3 4 5 6; do post "$U"; sleep 3.5; done; echo

# ② 绕过：大小写变体独立 5 次配额
for i in 1 2 3 4 5; do post 'Zzrl-B7Q2@Example.Invalid'; sleep 3.5; done; echo

# ③ 反向对照：空格变体被 trim 回原串 → 429
post " $U"; echo
```

## 6. 变体池（N 个变体 ≈ 5×N 次尝试 / 窗口）
- 大小写：local / domain 的任意子集全大写（4 段以上即 2^n 种，注意 SMTP 上 domain 大小写不敏感、local 大小写敏感性依赖服务商；服务端若按原串查库仍能命中真实账号）
- plus 子地址：`user+a1@dom`、`user+a2@dom` …（服务端若未剥离 +tag 会当作不同键；是否仍能登录真实账号取决于其账号解析实现，需单发正控确认）
- 域名尾点：`user@dom.com.`（本实现未归一，实测可作独立键）
- Unicode 同形 / 全角字符
- `%2e` 等编码形式（视服务端是否解码后再取键）
- 每换一个变体先打 1 发确认是 401 而非 429，再吃满 5 发

## 7. 判据速查
成立需同时满足：
1. 同一字面串第 6 发 429（本环境 len=69，无 Retry-After）；
2. 该串仍处 429 时，变体返回 401 且与普通失败逐字节同形；
3. 该变体再连发 4 发仍全 401（独立配额）。
缺任一条 → 不成立，勿下结论。

## 8. 失败时的常见原因
- 变体返回 429：服务端做了小写化 / 去点 / 去 tag 归一，或键是账号数据库 ID。
- 变体 401 但第 5 发内就 429：键实为出口 IP 或 IP+用户名，需按 IP 维度重做对照（换出口）。
- 429 带 Retry-After 且窗口 >=1h：不是同一实现，别套本条。
- 所有尝试无 Set-Cookie、口令全 401：说明只是限速可绕，**不等于拿到会话**；口令预算要另算，别把它当"已打穿"。
- 若目标后面有 CDN/边缘层，429 可能来自边缘（响应体是 CDN 页面），与后端 per-username 计数无关，先看字节数和 content-type。

## 9. 影响与边界
- 影响：per-account 限速失效，定向在线口令猜测的上界从 5 次/5 分钟变为 5×N 次/5 分钟；配合代理换 IP 可再叠加（本实现计数不含 IP）。
- 局限：只是"限速可绕"，不构成认证绕过；仍需口令命中才拿到会话；未观察到 Set-Cookie 前的任何越权。分级 low 合理。
