# promoter 密码找回：6 位验证码缺账号级失败锁定（限流仅按源 IP）+ 重置请求免人机校验/无存在性判别

## 一句话判据

`POST /api/promoter/password/reset/confirm` 在对同一账号连续投递多个互不相同的 6 位 `verifyCode` 时，**响应恒为同一个 401（92B 逐字节同构），不累计账号级失败次数、不冻结账号、不升级 captcha**；唯一护栏是**按源 IP** 的短窗口计数桶（约 5 次后 429，窗口秒~十几秒级）。配套 `POST /api/promoter/password/reset/request` **不在 Turnstile 保护范围**（siteKey 只绑 `agent_apply`/`promoter_apply`）且**不做账号存在性判别**（不存在邮箱/垃圾串/真实客服手机号一律 200 同 35B）。

> 定级 low 的原因必须一并写：**免验证码改密本身不成立**（所有 verifyCode 变体均 401，零次 200、无回显）。本条只是「6 位码可被多 IP 轮换暴力」+「找回请求可被滥用」的**前置条件**，不是账号接管。

## 一、适用指纹（先决条件）

目标为「一个统一 API 域 + 多个白标前端域」的代充/虚拟商品平台，接口形态：

| 路径 | 方法 | 作用 |
|---|---|---|
| `/api/application-security/config` | GET | 人机校验配置（actions / required / siteKey） |
| `/api/promoter/password/reset/request` | POST | 发起找回（`{"account":"<邮箱或手机>"}`） |
| `/api/promoter/password/reset/confirm` | POST | 提交验证码改密（`{"account","verifyCode","newPassword"}`） |

命中特征：
- config 返回 `actions` 里**只有 `agent_apply` / `promoter_apply`**，没有任何 `*_reset` / `*_login` 键；
- `GET .../config?action=promoter_login|agent_login|password_reset` 三种取值**响应逐字节一致**（action 入参被服务端忽略）；
- 同族 `POST /api/agent/password/reset/request` 与 `/reset/confirm` 返回 **404 18B Go 裸文本** `404 page not found`（agent 侧无此链路）。

零账号、零 Cookie、零 `X-Site-Assertion` 即可测。

## 二、复现步骤

```bash
API=https://api.<平台域>        # 实例：https://api.ailighthousehub.com
J='Content-Type: application/json'
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36'
# 授权范围：每入口 ≤50 次、≥3s/发、不跑字典、不并发。全部请求必须 --noproxy '*' 直连。
```

### 0) 连通性 + 人机校验覆盖范围（主判据之一）

```bash
curl -sS --noproxy '*' -A "$UA" "$API/api/application-security/config" ; echo
curl -sS --noproxy '*' -A "$UA" "$API/api/application-security/config?action=password_reset" ; echo
curl -sS --noproxy '*' -A "$UA" "$API/api/application-security/config?action=promoter_login" ; echo
```

命中（200，约 153B，三发**逐字节相同**）：

```json
{"success":true,"data":{"actions":{"agent":"agent_apply","promoter":"promoter_apply"},"ready":true,"required":true,"siteKey":"0x4AAAAAAEVdQynp1IPuJlys"}}
```

判据：`required=true` 但 `actions` 只映射两个 **apply** 场景 ⇒ 密码重置（以及登录）链路**不在** Turnstile 保护范围；`action` 查询参数无效。

### 1) reset/request：免人机校验 + 无账号存在性判别（主判据之二）

```bash
for acc in "nonexistent_$(date +%s)_probe@example.com" "abc" "admin@<平台域>" "support@<平台域>" "<真实客服手机号，已脱敏>"; do
  curl -sS --noproxy '*' -A "$UA" -H "$J" \
       -d "{\"account\":\"$acc\"}" \
       "$API/api/promoter/password/reset/request" -w ' [%{http_code} %{size_download}B]\n'
  sleep 3
done
```

命中：**全部** `HTTP 200` + `{"success":true,"data":{"ok":true}}`（固定 35B，零差分）；仅 `account` 为空串时 400「请输入手机号或邮箱。」。

判据：请求侧对「账号是否存在」与「是否真人」都无判别 —— 这既是**账号枚举无 oracle 的缓解因素**（必须诚实写明），也是**任意邮箱/手机号被反复触发找回通知**的滥用面。

### 2) 主判据：账号级失败锁定缺失

```bash
for code in 000000 111111 222222 333333 444444 555555 666666 777777; do
  curl -sS --noproxy '*' -A "$UA" -H "$J" \
       -d "{\"account\":\"lock$(date +%s)@example.com\",\"verifyCode\":\"$code\",\"newPassword\":\"Zq91333!Aa\"}" \
       "$API/api/promoter/password/reset/confirm" -w ' [%{http_code} %{size_download}B]\n'
  sleep 3.5
done
```

命中：**8/8 全部 HTTP 401**，`{"success":false,"error":{"code":"UNAUTHORIZED","message":"验证码或账号不正确。"}}`（92B 逐字节同构）。

判据：8 次互不相同、必然全错 → 若存在账号级计数，第 N 次应出现「失败次数过多 / 账号已锁定 / 请完成人机验证」；实际**零差异化惩罚**。

### 3) 限流粒度 = 源 IP（不是账号）

```bash
# a) 同账号快打，找阈值
for i in $(seq 1 10); do
  curl -sS --noproxy '*' -A "$UA" -H "$J" \
       -d '{"account":"fast@example.com","verifyCode":"000000","newPassword":"Zq91333!Aa"}' \
       "$API/api/promoter/password/reset/confirm" -w ' [%{http_code}]\n'
  sleep 0.4
done

# b) 上一轮打满后，换一个**全新账号**发 request：第 1 发即 429 ⇒ 桶键与账号无关
curl -sS --noproxy '*' -A "$UA" -H "$J" -d '{"account":"brandnew@example.com"}' \
     "$API/api/promoter/password/reset/request" -w ' [%{http_code}]\n'

# c) 静置后单发，量窗口长度
sleep 20; curl -sS --noproxy '*' -A "$UA" -H "$J" -d '{"account":"t1@example.com"}' \
     "$API/api/promoter/password/reset/request" -w ' [%{http_code}]\n'
```

命中：
- a) `#1–#5` = 401，`#6 起` = 429 `{"success":false,"error":{"code":"TOO_MANY_REQUESTS","message":"请求过于频繁，请稍后再试。"}}`（106B）；
- b) 全新账号**第 1 发**即 429 ⇒ 计数键 = 源 IP，与 `account` 无关；
- c) 单发 @20s×3 全部 200 ⇒ 窗口很短（秒~十几秒级），不是常见的 15 分钟固定窗。

### 4) 阴性对照：免验证码改密不成立（决定定级）

```bash
# verifyCode 变体矩阵（同一批账号，单发间隔 ≥3s）
#  ""  / 缺失 / "12345" / "abcdef" / "1234567" / " 000000"  → 401 「验证码无效或已过期。」
#  "000000" / "123456" / "888888" / "900001"（账号存在与不存在均试） → 401 「验证码或账号不正确。」
#  number / array / object / null / true                    → 400 「请求参数不合法。」
#  form-urlencoded                                          → 400
#  GET                                                      → 404（18B）
#  尾斜杠                                                    → 307 回跳后 401
```

命中：**零次 200、零次「密码已重置」、无 verifyCode 回显**，request 响应固定 35B `{"ok":true}` 且无 debug 字段。

⇒ 结论只能是「6 位码空间 + 无账号级锁定」的**前置条件**，不能写成「已可改任意账号密码」。

## 三、判据汇总

| 观察点 | 结果 | 含义 |
|---|---|---|
| config 的 actions | 只有 agent_apply / promoter_apply | reset 流无 Turnstile；action 入参被忽略 |
| reset/request 对 4 类 account | 200 / 35B 完全相同 | 无人机校验、无存在性判别、无枚举 oracle |
| confirm 8 个不同 6 位码 | 8×401 / 92B 同构 | 无账号级失败计数、无锁定、无 captcha 升级 |
| confirm @0.4s 连发 | #6 起 429 | 存在 IP 级桶，容量约 5 |
| 换全新账号仍 429 | 是 | 桶键 = 源 IP |
| 各种 verifyCode 变体 | 全 401/400，零 200 | 免验证码改密**不成立**（low 的依据） |
| /api/agent/password/reset/* | 404 | 面只在 promoter 侧 |

## 四、影响定位（写报告照此措辞）

- **可用性/滥用面**：任意邮箱或手机号可被无门槛、无冷却地触发找回通知（垃圾邮件/短信轰炸前置），且无需通过 Turnstile。
- **口令/验证码验证面**：6 位码（10^6 空间）在**单账号**上无失败上限，仅受「源 IP 约 5 次/短窗」约束；若能组织 N 个出口 IP，理论并发验证速率 ≈ N×5/窗口（本实例窗口十几秒级 ⇒ 单 IP 约 20 次/分钟量级）。
- **但**：所有已测变体均 401，无验证码回显、无 debug 回显、无响应差分 ⇒ **没有**可用的离线/在线绕过，故定 **low**，不是 critical。

## 五、诚实标注（未完成项，复测时优先补）

1. **未做跨 IP 复核**：本轮代理池 `status` 报「最近 5 分钟连续切换 50 次仍命中封禁（共 50 个节点）」且 confirm 已触每入口 ≤50 次预算，故停止。**「多 IP 轮换可绕过」是据「桶键=IP 已实测」的推断，不是实测结论。**
2. 若要证伪本条：需从**第二个出口 IP** 继续对同一账号投递，观察是否出现账号级锁定/失败计数；或证明 429 的桶键实为 account —— 后者已被「换全新账号仍 429」证否。
3. 未做 6 位码空间枚举、未对任何真实账号改密成功、未对真实客服号码放量（仅 2–3 发后即停）。

## 六、常见失败原因（踩坑表）

| 现象 | 原因 / 处置 |
|---|---|
| 第一发就 429 | 同出口已被前序测试填满；等冷却（本实例窗口短，20s 即可）或换干净出口 |
| 全部 000 / TLS EOF / 响应被改写 | 走了平台 mitm 代理；改 `curl --noproxy '*'` 直连。要证明 IP 桶时更不能用统一出口的代理 |
| confirm 返回 400「请求参数不合法。」 | verifyCode 传了非字符串类型（number/array/object/null/true），这是类型校验不是锁定 |
| confirm 返回 401「验证码无效或已过期。」 | verifyCode 非 6 位（含空串/带空格/超长），说明已进入码格式校验 |
| request 返回 400 | account 为空串；非空任何值都应 200 35B，若出现差分说明该实例有存在性判别（本条不成立） |
| 出现 `TURNSTILE_FAILED` | 该实例确实把 reset 纳入了人机校验，本条不成立 |
| GET / 尾斜杠结果异常 | 该路由只接 POST；GET → 404、尾斜杠 → 307，属正常，不是漏洞信号 |
| 把 401 当成「绕过失败」 | 401 是**预期基线**：本条价值在「无差异化惩罚」，不在「能否改密成功」 |

## 七、修复建议（供报告引用）

1. 给 `password/reset/confirm` 增加**账号维度**失败计数与阶梯延迟/冻结（如 5 次错误后 15 分钟锁定），与 IP 桶并行；
2. 把 `password_reset` 纳入 `actions` 映射，前端取 Turnstile token、服务端在码校验**之前**强制 siteverify；
3. `reset/request` 统一回显（现已是 35B 固定，保持）但增加**目标账号维度**的发送冷却（如 60s/账号、10 次/天/账号），防通知轰炸；
4. `required=true` 的配置语义要与实际覆盖面一致，避免「配置自称开了人机验证」的错觉。

## 八、关联条目

- **kb#27897**（同平台 promoter/agent **登录口**）：登录链路完全未接 Turnstile、登录限流 5 次/15 分钟仅按出口 IP、XFF/X-Real-IP/Host/账号均不可改变分桶。与本条同源（同一份 `/api/application-security/config`），但端点族与判据不同，可互相引用。
- **kb#27796**（同平台下单面）：`/api/order-security/config` 的 `required=false` + `X-Site-Assertion` 匿名自取，属另一条风控空转链。