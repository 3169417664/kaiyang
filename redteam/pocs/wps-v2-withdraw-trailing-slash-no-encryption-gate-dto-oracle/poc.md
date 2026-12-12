# /wps/v2/transaction/withdraw/（尾斜杠）缺失加密门 → 零凭据 DTO 字段/类型 oracle

> **与已有条目的关系（不要混用）**
> - `kb#753`：canonical `/wps/transaction/withdraw` 与 `/wps/v2/transaction/withdraw`，**必须**先匿名取 RSA 模数 + 构造 `{RSA,DES}` 信封，才能触发 Jackson 绑定并拿到 6 字段。
> - `kb#725`：v2 端点**带有效会话**时的 DTO 泄露（info-expose，4 字段）。
> - **本条增量** = 尾斜杠变体**完全不需要信封、不需要任何凭据**即可触发绑定；并新增 `device` 字段，给出 v1 同址一致性，以及"该路径在有效会话下落到 #543 路由级泛化"的边界闸。

## 一、前置条件（极简）
- 零凭据：**不发 `Authorization`**。
- **不需要** `Encryption` / `X-RSA` 信封，**不需要**调 `/wps/session/key/rsa` 取模数。
- 固定头族：`Merchant: <merchant>` / `Device: web` / `Language: CN` / `Content-Type: application/json;charset=UTF-8`
- `curl -s --noproxy '*' -4 -k --path-as-is`（`--path-as-is` 必需，否则客户端可能归一化尾斜杠）；单线程间隔 ≥1.35s。

## 二、与 canonical 的硬分叉（第一步就分叉）

| 路径 | 请求体 | 观测 |
|---|---|---|
| `/wps/v2/transaction/withdraw` | `{"amount":{"x":1}}`，无信封无凭据 | `400 / 107B` `{"errorCode":"encryption.required","message":"登入失败，请重新登录 (#652-...)"}` |
| `/wps/v2/transaction/withdraw/` | 同上 | `400 / 255B` **裸文本**：`Can not deserialize instance of java.math.BigDecimal out of START_OBJECT token  at [Soucommand execution validation: com.tcg.gateway.controller.core.BehaviorRequestWrapper$1@<hash>; line: 1, column: 2] (through reference chain: com.tcg.gateway.to.request.WithdrawInfo["amount"])` |

⇒ 尾斜杠形态把「取模数 + 构造信封」两步完全省掉。
（`[Soucommand execution validation: ...]` 是日志管道对 `at [...]` 做关键词替换的显示产物，与命令执行无关。）

## 三、字段存在性/类型双判 oracle（零凭据、无信封）

同一 URL，逐字段把标量换成 JSON 对象 `{"x":1}`：

| 字段 | 回显精确类型 | 观测 |
|---|---|---|
| `amount` | `java.math.BigDecimal` | 400 / 255B，`WithdrawInfo["amount"]` |
| `check` | `java.lang.String` | 400 / 250B |
| `bankCardId` | `java.lang.String` | 400 / 255B |
| `password` | `java.lang.String` | 400 / 253B |
| `verificationCode` | `java.lang.String` | 400 / 261B |
| `groupId` | `java.lang.Integer` | 400 / 253B |
| `device` | `java.lang.String` | 400 / 251B |
| `currency`（不在 DTO） | — | **401 / 87B** `{"errorCode":"login.not.session","message":"请先登入 (#385-...)"}`，无类名、无 reference chain |
| 随机键 `zzzNoSuchKey9q7` | — | 401 / 87B（同 currency） |

**判据**：`400 + reference chain` = 字段存在，且类型即回显类型；`401 #385` = 字段不存在。
`currency` 传对象被静默忽略并落 401，说明该类关闭了 `FAIL_ON_UNKNOWN_PROPERTIES`，所以 400/401 分叉是**真实的字段存在性信号**。

v1 同址 `/wps/transaction/withdraw/` 完全一致（`amount` 传对象 → 400/255B 同款原文；合法类型体 → 401/87B #385）。

## 四、影响边界闸（必做，否则会误报）

用自建号现场重登取活 token，先做**正控**：canonical + 合规信封 + 合法体 → `400 / 96B` `#368` 余额不足，`x-module-id: WTHDRW3`（证明链有效）。
再对尾斜杠发 13 种变体（合法体 / 错资金密码 / `amount=0` / `amount="100"` / `check="v1"` / 缺 password / 追加 `customerId`+`accountId` / 空体 `{}` / 合法信封 / 头 `ModuleId: WTHDRW3` / query `?moduleId=WTHDRW3` / 无 Merchant 头 / 双尾斜杠 `//`）：

**全部** `400 / 128B` `{"success":false,"errorCode":"function.not.available","message":"功能维护中，请稍后再试或联系客服 (#543-...)"}`，且 `x-module-id` 为空。
⇒ #543 是**路由级泛化拒绝**，body/密码/模块头/租户都不影响，业务层未被调用，不产生出款单、不进 #368 余额门、无受理态。

其它形态：无体 → `500 / 124B` `request_body_required #860`（x-module-id 亦空）；GET/PUT/DELETE → `500 / 111B` `http_method_not_support #459`（POST-only）。
零动账取证：`GET /wps/v2/wallets/balance` 前后逐字节同构（md5 `c4c5da4e11f3`，accountId 1358123986，余额全 0）；`GET /wps/relay/MCSFE_getPaymentConfirmationList` → `{"success":true,"value":[]}`。

## 五、路由真实性对照（排除拼写巧合）
带会话 + 合法体：`/wps/v2/transaction/withdrawZZZ9q7/`、`/wps/v2/transaction/zzz9q7/`、`/wps/v2/transaction/deposit/` 均 `500 / 102B` `#855 rest_not_found`；
**唯独** `/wps/v2/transaction/withdraw/` 回 `400 / 128B #543`（零凭据时 `401 #385`）⇒ 命中独立注册 handler。

## 六、证伪条件
1. 尾斜杠 + 零凭据 + `amount={"x":1}` 返回 `400 / 107B encryption.required #652`（加密门在位）。
2. `currency` 传对象也返回 400 + reference chain（则该类会报未知键，双判 oracle 不成立）。
3. 该路径在有效会话下能回到 `#368` 余额门或产生受理态（则 #543 不是路由级泛化）。

## 七、失败时的常见原因
1. 客户端归一化了尾斜杠（未加 `--path-as-is`）→ 回落 canonical 的 `#652`，误判"没有这个面"。
2. 多带了 `Authorization` → 分支改变，看不到裸 Jackson 原文。
3. 缺 `Merchant` 头 → 租户路由失败，落别的档。
4. 并发过高 → 该站对单会话敏感，`-4 -k --noproxy '*'`、单线程 ≥1.35s 才稳定。
5. 把 `[Soucommand execution validation: ...]` 误读成命令执行线索——它只是显示层的字符串替换。