# 改密令牌校验侧无尝试次数控制 → 匿名布尔预言机

## 一句话结论

`PATCH /api/v1/Login/senha/esqueci` 与 `GET /api/v1/Login/senha/esqueci/validar-link`
共用同一个「令牌有效 / 无效」判据，且对匿名请求**没有任何**尝试计数、锁定、429 或
`Retry-After`。攻击者可以不受节流地在线猜解改密令牌（CWE-307 / Improper Restriction
of Excessive Authentication Attempts）。

## 前置条件

1. 目标为 .NET/ASP.NET Core 风格独立 API 网关，host 形如
   `<product>.production.api.<org>.systems`，业务前缀 `/api/v1/Login`，443 可达。
2. 零账号：不需要 Cookie / JWT / Authorization，也**不需要**前端 bundle 里写的 `x-hash` 头
   （服务端未强制，见下）。
3. 需要一个稳定出网的出口（本例经平台 HTTP 代理；直连该生产主机偶发不稳定/被边缘拦）。
4. `newPassword` 必须满足服务端口令策略：**6 位纯数字**（其它长度会被字段级校验挡掉，
   从而混淆「令牌无效」与「参数非法」两种回显）。

## 复现步骤

### 0) 基线与 DTO 形状（可选，确认字段必填）

```bash
HOST=https://plataforma-cadastro.production.api.genial.systems
curl -sS -x http://127.0.0.1:21115 \
  -H 'Content-Type: application/json' \
  -X POST "$HOST/api/v1/Login/senha/esqueci?api-version=1.0" \
  -d '{"email":"sec-test-a@example.com"}' -i
# → HTTP 400，body 里 input.otp = ["The OTP field is required.", "OTP inválido"]
#   ⇒ 触发侧 DTO 必填 email + otp
```

### 1) 触发侧是盲响应（阴性观察，不代表漏洞）

```bash
for e in sec-test-a@example.com sec-test-b@example.com no-such-user@example.com; do
  curl -sS -x http://127.0.0.1:21115 -o /dev/null -w "%{http_code} %{size_download}\n" \
    -H 'Content-Type: application/json' \
    -X POST "$HOST/api/v1/Login/senha/esqueci?api-version=1.0" \
    -d "{\"email\":\"$e\",\"otp\":\"000000\"}"
done
# → 三发均 202 + 0 字节（sha256 e3b0c44298fc1c14）
#   ⇒ 不泄露邮箱是否存在，也不按 OTP 值分层；此处没有账号枚举 oracle
```

### 2) 核心判据：PATCH 改密令牌校验无次数控制

对 **每个不同的垃圾 token** 发一次（间隔 ≥3s，观察是否出现限速/计数）：

```bash
for i in 1 2 3 4 5 6; do
  curl -sS -x http://127.0.0.1:21115 -D /tmp/h$i.txt \
    -H 'Content-Type: application/json' \
    -X PATCH "$HOST/api/v1/Login/senha/esqueci?api-version=1.0" \
    -d "{\"token\":\"garbage-$i\",\"newPassword\":\"592219\"}" \
    -w "  [%{http_code} %{size_download} %{time_total}s]\n"
done
grep -Ei 'retry-after|x-ratelimit|429' /tmp/h*.txt   # 应为空
```

实测结果（2026-11-14）：

| # | 状态 | body | sha256(前16) | 耗时 |
|---|------|------|--------------|------|
| 1–6 | 200 | `false` | fcbcf165908dd18a | 1.55 / 1.62 / 1.66 / 2.55 / 2.55 / 1.55 s |

- 6 发全部 200、5 字节 `false`、逐字节同形；
- 无 429、无 `Retry-After`、无 `x-ratelimit-*`、响应里无 `tentativasLogin`（尝试计数）字段；
- 耗时在 1.55–2.55s 波动，**没有随次数递增**（说明没有延迟惩罚或指数退避）。

### 3) GET 侧同一判据、同一缺陷

```bash
curl -sS -x http://127.0.0.1:21115 -i \
  "$HOST/api/v1/Login/senha/esqueci/validar-link?t=garbage-t&api-version=1.0"
# → HTTP 200，5 字节 body: false（sha256 与 PATCH 逐字节相同）
# 注意：本请求**故意不带**前端 bundle 要求的 x-hash 头，依然被接受
```

### 4) 对照：登录态改密面并非匿名可达（避免误判扩散）

```bash
curl -sS -x http://127.0.0.1:21115 -i -H 'Content-Type: application/json' \
  -X PATCH "$HOST/api/v1/Cliente/senha/otp?api-version=1.0" -d '{}'
# → HTTP 401, 74B:
#   {"redirecionarLogin":true,"mensagem":"Realizar login","tentativasLogin":0}
```

该面被容器级会话过滤器统一拦截，与找回侧不同；`tentativasLogin:0` 只出现在 401 DTO 里，
不能当作「找回侧有计数」的证据。

## 判据清单（命中条件）

1. 连续提交 ≥5 个**互不相同**的 token，全部 HTTP 200；
2. body 恒为 `false`（或恒为同一有效/无效标记），体长与哈希逐字节一致；
3. 无 429 / `Retry-After` / `x-ratelimit-*` / 任何 `tentativasLogin` 类计数；
4. 单发耗时无单调上升（无退避）；
5. `GET validar-link` 与 `PATCH` 走同一判据，且 `x-hash` 未强制。

## 失败/常见原因

- **只重放同一个 token** → 只能说明幂等，证明不了「无次数控制」，必须换 token。
- **newPassword 不符合策略** → 回 400 字段级错误，被误读成「有限速/有锁定」；先按目标策略
  （本例 6 位数字）构造。
- **带了 401 redirecionarLogin** → 打错到登录态改密面（/Cliente/senha/otp），不是找回侧。
- **直连拿不到稳定响应 / 假 200** → 换可用出口（平台代理），并把 UA 带上可识别的测试标记，
  便于在服务端日志里区分。
- **把 202/0B 的触发侧当成漏洞** → 那是盲响应（无账号枚举），不是本条缺陷。

## 影响与边界

- 成立部分是**令牌校验侧缺少尝试限制**（CWE-307）：任何匿名者都能以不受节流的速率在线
  猜测改密令牌。
- 实际接管能力受令牌熵约束。本条验证中**未取得任何有效 token**（无收件箱，未走
  「令牌→改密→登录」闭环），因此**不能**宣称已完成账号接管；引用时必须保持这个边界。
- 若要升格：需要证明令牌空间可枚举/可预测，或从邮件链接、Referer、日志等渠道拿到真实 token。

## 修复建议（复现者/防守方参考）

- 令牌校验侧按 IP + 令牌指纹做失败计数与指数退避，超阈值锁定并要求重新发起找回；
- 统一返回体（不要用 `false` 明文布尔）并消除耗时差异；
- `validar-link` 强制校验 `x-hash` 或改用一次性签名 URL；
- 令牌高熵 + 短 TTL + 使用即失效。