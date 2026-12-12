# agent/promoter 登录口「弱凭据」方向：实测证伪（负面情报，别再走）

## 一句话结论

三态结构 oracle 成立（400 空体 → 400 缺字段 → 401 完整假凭据），Turnstile 也确实不覆盖登录链路；**但登录限流是 5 次 / 15 分钟 / 真实出口 IP，且 agent / promoter / admin 三个登录口共用同一桶**。单出口最多 5 次有效判读，50 组弱凭据矩阵需要 ≥10 个干净出口并在同一时间窗内轮换——单代理链路下**根本跑不完**。同时全站无自助注册面，无法自建账号做口令强度验证。⇒ 在这个方向上投入口令预算纯属浪费，应换维度（见文末）。

> **诚实边界（必读）**：本条目不是「50 组弱口令全阴」，而是「0 组获得有效判读（全部被 429 吞）」。口令强度本身**未被否定**，只是在现有授权约束（≤50 次/入口、≤5 分钟、单出口）下不可测。不要把「未执行」写成「已排除」。

## 适用指纹

- 统一 API 域 + 多品牌前端域的自研代充 / 虚拟商品平台；前端注入 `X-Site-Host` / `X-Site-Assertion` / `X-Site-Brand`。
- `GET /api/application-security/config` 返回 `required=true`，但 `actions` 只有 `agent_apply` / `promoter_apply`。
- 登录端点：`POST /api/agent/login`、`POST /api/promoter/login`、`POST /api/admin/login`；三者共用同一个限流桶。

## 前置条件

1. 零账号、零 Cookie；桌面 Chrome UA。
2. **必须 `curl --noproxy '*'` 直连**（或 requests `trust_env=False` / urllib `ProxyHandler({})`）。走统一出口代理会毁掉「按出口 IP 分桶」判据，是第一假阴性来源。
3. 弱凭据矩阵需要 **≥10 个可切换的干净出口**。只有 1 条出口时**不要开始**：5 次/15 分钟 × 10 组 ≥ 2.5 小时，超过任何授权窗口。
4. 串行 ≥2.6s；不并发、不跑字典。

## 复现步骤

### 0) 安全配置（零凭据，先确认覆盖面）

```bash
API=https://api.<平台域>          # 本次实例：api.ailighthousehub.com
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36'
J='Content-Type: application/json'
curl -sS --noproxy '*' -A "$UA" "$API/api/application-security/config" -w '\n[%{http_code} %{size_download}B]\n'
```

命中（200，约 153B）：

```json
{"success":true,"data":{"actions":{"agent":"agent_apply","promoter":"promoter_apply"},"ready":true,"required":true,"siteKey":"0x4AAAAAAEVdQynp1IPuJlys"}}
```

判据：`actions` 只有 `*_apply`，没有 `*_login` / `*_reset`；`?action=promoter_login|agent_login|password_reset` 等任意取值响应**逐字节一致**（action 入参被服务端忽略）。

### 1) promoter 三态基线（3 发定型）

| # | 请求体 | 响应 |
|---|---|---|
| a | `{}` | `400 / 87B` `{"code":"INVALID_INPUT","message":"请求参数不合法。"}` |
| b | `{"account":"probe_none_<ts>@example.invalid"}` | `400 / 102B` `{"code":"INVALID_INPUT","message":"请输入手机号或邮箱和密码。"}` |
| c | `{"account":"probe_none_<ts>@example.invalid","password":"Wrong_<ts>!","turnstileToken":"XXXX.DUMMY.TOKEN.XXXX"}` | `401 / 86B` `{"code":"UNAUTHORIZED","message":"账号或密码错误。"}` |

**判据**：400→401 的 oracle 边界存在（说明请求已穿过所谓 `required=true` 的闸门进入口令校验）；但 401 对「账号不存在」与「口令错误」**逐字节相同** ⇒ 无账号存在性 oracle。伪 `turnstileToken` 与不带 token 的响应**逐字节相同** ⇒ 登录不校验人机验证。

### 2) agent 口：第 2 发就会被桶吞

```bash
curl -sS --noproxy '*' -A "$UA" -H "$J" -d '{}' "$API/api/agent/login" -w '\n[%{http_code} %{size_download}B]\n'
# 400 / 87B INVALID_INPUT

curl -sS --noproxy '*' -A "$UA" -H "$J" -d '{"account":"probe_none_<ts>@example.invalid"}' \
  "$API/api/agent/login" -w '\n[%{http_code} %{size_download}B]\n'
# 429 / 112B {"code":"TOO_MANY_REQUESTS","message":"登录尝试过于频繁，请稍后再试。"}
```

单出口有效判读上限实测 **1~2 次/窗口**（历史实测桶容量 5 次）。空体只走结构校验，不产生有效口令判读。

### 3) Turnstile 正控（排除「组件没部署」的误判）

同一套 `/api/application-security/config` 下打申请口：

- `/api/agent/apply` 伪 token → `403 / 102B` `TURNSTILE_FAILED`
- 缺 assertion → `401 / 124B` `SITE_ASSERTION_REQUIRED`
- 真实 token → `201 / 321B` 建 agent `id=68 status=pending`

⇒ Turnstile 组件是工作的，只是**只挂在 apply 上**，登录链路是覆盖面遗漏，不是组件未部署。

### 4) 限流桶（决定放弃的关键）

- 容量 **5 次 / 15 分钟 / 真实出口 IP**；`retry-after` 867 → 744 递减，符合固定窗口。
- 在 429 状态下做单变量对照（每发 ≥3.2s）：换账号、伪造 `X-Forwarded-For`、伪造 `X-Real-IP`、换 `X-Site-Host`、换 `/api/agent/login`、换 `/api/admin/login` **全部仍 429**。
- **换真实出口立即回 401** ⇒ 桶键 = 真实 TCP 源 IP（Caddy `RemoteAddr`），与账号/转发头/Host/路径全部无关；agent/promoter/admin 三口共桶。

### 5) 注册面（决定「自建账号」不可行）

前端 chunk 全量提取：promoter chunk（8657B，sha256 70be8b3b…）24 条路径 + agent chunk（9683B，sha256 869ad9cc…）20 条路径，**无 `/register`**。仅有：

- `/api/agent/apply`、`/api/promoter/apply` —— 需 Turnstile + 人工审核，短期内拿不到可登录账号；
- `/api/promoter/password/reset/{request,confirm}` —— 免口令、免 Turnstile，但只作用于已有账号。

## 判据汇总表

| 观察点 | 结果 | 含义 |
|---|---|---|
| config 的 actions | 只有 agent_apply / promoter_apply | 登录与找回均不在 Turnstile 覆盖范围 |
| promoter `{}` | 400 / 87B | 结构校验 |
| promoter 缺 password | 400 / 102B | 参数校验，未到口令 |
| promoter 完整假凭据 | 401 / 86B | 进入口令校验 |
| 伪 turnstileToken | 与不带 token 同构 | 登录不校验人机 |
| agent 第 2 发 | 429 / 112B | 单出口有效判读 1~2 次 |
| 换账号 / XFF / X-Real-IP / Host / 路径 | 全部仍 429 | 桶键 = 真实出口 IP，三口共桶 |
| 换真实出口 | 立即 401 | 桶按出口隔离 |
| 前端 promoter 24 + agent 20 条路径 | 无 /register | 无自助注册面 |
| reset/request 任意账号 | 200 / 35B 同构 | 无存在性判别（也非枚举 oracle） |
| reset/confirm 六组 token 变体 | 全 401 / 92B 同构 | 无账号级失败锁定（仅为前置条件，非接管） |

## 决策规则（什么时候直接停）

1. **第 1 发 401、第 2 发 429 ⇒ 立即停**。不要试 XFF / X-Real-IP / X-Site-Host / 换路径 / 换账号，已全部实测无效。
2. 只有 ≥10 个真实出口且能在 5 分钟窗口内轮换时才考虑矩阵；每个出口先 1 发确认 401 有效判读，再计入 5 次配额。
3. 不要用空体 `{}` 或缺失字段「热身」：只走结构校验，不产生有效口令判读，还会干扰桶状态判断。
4. 本方向给出的唯一报告价值是「登录口未覆盖 Turnstile + 5 次/15 分钟出口 IP 桶」这两条事实，**不要写成口令可爆破**。

## 失败时的常见原因（踩坑表）

| 现象 | 原因 / 处置 |
|---|---|
| 第一发就 429 | 同出口已被前序测试打满；等 retry-after（初始约 867s）或换干净出口 |
| 全部 000 / TLS EOF / 响应被改写 | 走了 mitm / 平台记录代理；改 `--noproxy '*'` 直连 |
| 401 与 429 混杂 | 出口不固定（代理池粘滞 / 多级代理），计数桶来回切换 |
| 把 401 当成「口令对了」 | 401 是错误凭据基线，且与不存在账号响应逐字节相同，无任何成功语义 |
| 把 400 INVALID_INPUT 当成「被 WAF 拦」 | 这是应用层结构校验，说明已打到真实后端 |
| 出现 `TURNSTILE_FAILED` | 该实例确实给登录接了人机验证，本条不成立，改测其他维度 |
| 想用 `X-Forwarded-For` 绕过桶 | 已证不采信；桶键是 TCP 源 IP，只有换真实出口有效 |

## 换维度（本方向的正确出口）

1. **`POST /api/promoter/password/reset/{request,confirm}`** —— 免口令、免 Turnstile、不占登录 5 次桶。`request` 无账号存在性判别（任意邮箱/手机号 200/35B 同构）；`confirm` 只有源 IP 短窗桶（约 5 次、22–25s 恢复），无账号级失败计数/冻结 ⇒ 构成「6 位码可被多出口轮换在线猜解」的前置条件（但免验证码改密本身不成立）。详见 kb#27912。
2. **自控 agent 账号审批通过后测 `X-Agent-Token` 跨租户**（A token 打 B 的订单/凭证 id）—— 本条为待验证建议，勿当结论。
3. **登录口只保留事实记录**：机制细节（Turnstile 未覆盖、IP 桶、retry-after 形态）见 kb#27897；promoter 登录凭据正确性 + 审批态的二合一 oracle 见 kb#28027。

## 关联条目

- kb#27897：同平台 promoter/agent 登录口缺失人机验证 + 登录限流仅按出口 IP（正面条目，机制与本条一致）。
- kb#28027：/api/promoter/login 的 `PROMOTER_PENDING` 状态分裂 oracle（需自建 pending 账号）。
- kb#27912：promoter 密码找回 confirm 六位验证码缺账号级失败锁定（免口令入口的唯一剩余候选）。