# POST /wps/v2/transaction/withdraw Jackson 绑定异常未包装 → WithdrawInfo DTO 类名与字段精确类型直出

> 来源：task#133 / finding_id 725（finding_checks.verdict=verified，findings.status=confirmed）
> 同根因互补条目（同一网关家族、不同端点与 DTO，勿混用）：
> - kb#618 `/wps/member/transferUpline` → `com.tcg.gateway.to.request.TransferUplineTO`，两字段均 `java.lang.String`，走 RSA/DES 信封
> - kb#698 `/lgw/crowdfunding/{purchase,initiate}` → `com.tcg.lgs.to.crowdfunding.*`，字段 `java.lang.Integer`，无需信封
> - kb#184 Jackson 未知字段 → `(N known properties: ...)`，无需登录态
> 本条是**提现（资金下发）写面**的实例，价值在 `amount` 为 `java.math.BigDecimal`、`bankCardId` 为 `String` 这两条与直觉相反的类型事实。

## 一句话
向提现接口 `WithdrawInfo` 的字段传 JSON 对象（START_OBJECT 顶替标量），服务端不统一包装 Jackson 异常，
HTTP 400 直接吐裸文本：`com.tcg.gateway.to.request.WithdrawInfo` + 四字段精确类型
（`check` / `bankCardId` / `password` = `java.lang.String`，`amount` = `java.math.BigDecimal`）。

## 影响面
- 泄露内部包路径 `com.tcg.gateway.to.request`、DTO 类名 `WithdrawInfo`、四个字段名与精确 Java 类型；
- **`amount` 是 `BigDecimal`**：构造提现/上分金额参数时应按小数、可负数语义去试，而不是字符串或整数分；
- **`bankCardId` 是 `String`**：前端展示为数字（`169427677`），服务端 DTO 实为字符串，绑卡/比对/越权试算时不要按 long 处理；
- 附带泄露 `com.tcg.gateway.controller.core.BehaviorRequestWrapper$1` 包装流实现类与对象哈希（WebLogic/Spring 侧实现细节）；
- 本次未据此取得任何数据回吐或资金动作 → **low**（纯契约还原）。

## 前置条件
1) 任一有效会员会话。该站可现场两键降级自建，无需真实极验：
   - `GET /wps/session/key/rsa?t=<毫秒>` → 200 / 十六进制 RSA 模数（当轮公钥）；
   - `PUT /wps/member/register/mobile`（信封内明文含 `mobileNum` / `countryDialingCode` / `password` / `confirmPassword` / `geetestChallenge="abc"` / `geetestSeccode="def|jordan"`）→ 200 `{"success":true,"value":{"customerId":...}}`；
   - `POST /wps/session/login`（同款垃圾极验值）→ `value.token` 即**裸 token**（`Authorization` 头不加 `Bearer`）。
2) 站点自身 `encrypt.js` 的 `{RSA,DES}` 信封：`Encryption` 头放对称密钥经 RSA 处理的密文，`X-RSA` 放当轮 RSA 模数，body 为 `{"value":"<DES密文>"}`，**业务明文在信封内**。
3) 头族固定：`Merchant: <前端硬编码租户头>` / `Device: web` / `Language: CN` / `ModuleId: WTHDRW3` / `Content-Type: application/json` / `Authorization: <裸token>`。
4) **无需正确资金密码、无需有余额**：异常发生在 Jackson DO 绑定阶段，早于余额门（#368）与密码门。

## 探针（逐发，单线程 ≥1.4s，`curl -s --noproxy '*' -4 -k -m 45`）
```
POST https://<target>/wps/v2/transaction/withdraw
Merchant: <merchant>
Device: web
Language: CN
Content-Type: application/json
Authorization: <裸token>
Encryption: <RSA信封>
X-RSA: <当轮模数>
ModuleId: WTHDRW3

{"value":"<DES密文>"}     # 内层明文见下表
```

| # | 信封内明文（节选） | 观测 |
|---|---|---|
| A 基线 | `{"check":"v2","amount":100,"currency":"HKD","bankCardId":169427677,"password":"<REDACTED>"}` | 400 / 96B **统一 JSON 包装**：`{"success":false,"errorCode":"account.balance.not.enough","message":"余额不足 (#368-…)"}`（无类名、无 reference chain） |
| B | `"amount":{"x":1}` | 400 / **256B** 裸文本：`Can not deserialize instance of java.math.BigDecimal out of START_OBJECT token ... (through reference chain: com.tcg.gateway.to.request.WithdrawInfo["amount"])` |
| C | `"check":{"x":1}` | 400 / **250B**：`java.lang.String out of START_OBJECT ... WithdrawInfo["check"]` |
| D | `"bankCardId":{"x":1}` | 400 / **256B**：`java.lang.String ... WithdrawInfo["bankCardId"]`（并非数字型） |
| E | `"password":{"x":1}` | 400 / **254B**：`java.lang.String ... WithdrawInfo["password"]` |
| F 位置对照 | 40 个未知身份候选键各 `{"x":1}` 在前，`check:{"x":1}` 放**最后一个键** | 400 / 253B，报错定位 `line 1, column 1070` |

原始报文里形如 `at [Soucommand execution validation: com.tcg.gateway.controller.core.BehaviorRequestWrapper$1@<hash>; line: 1, column: 15]`
是日志/过滤管道对 `at [Source: ...]` 做关键词替换后的显示产物（`Sou` + `rce` → `Soucommand execution validation`）。
**判据只看** `Can not deserialize instance of` 与 `reference chain: com.tcg.gateway.to.request.WithdrawInfo["<field>"]`，别被这串字样带偏。

## 对照组与两条附带结论
1) **3 个假键**（`noSuchKeyZZZ9q7` / `fakeIdentityKey` / `zzzMemberRef` 各传 `{}`）→ 静默忽略，仍回 `#368` / 96B 同构
   ⇒ 服务端关闭了 `FAIL_ON_UNKNOWN_PROPERTIES`，**裸异常不是设计行为**，是未捕获的 `MismatchedInputException` 直出。
2) **位置对照 F**：40 个未知键在前、唯一错类型键排最后，服务端仍完整遍历到 `column 1070` 才报错
   ⇒ 整批键被完整解析而非截断。可反向用作「未知键数量 / 字段位置」的 column 计数 oracle：
   候选字段名逐位后移，看报错 column 是否按预期增长，即可判定某个键是否被服务端识别。

## 判据 / 证伪条件
- **命中**：HTTP 400 + 约 250~256 字节裸文本 + 含 `Can not deserialize instance of` + `reference chain: com.tcg.gateway.to.request.WithdrawInfo["<field>"]`。
- **证伪**：对同一字段传对象却得到含 `errorCode` 的统一 JSON 包装（无 reference chain、无 `com.tcg.*`），
  或回显不含 DTO 类名与字段类型 → 结论不成立或已修复，停止投入。

## 失败时的常见原因
1) 信封不对（`Encryption` / `X-RSA` 没按当轮公钥生成）→ 网关解不开 body，根本到不了绑定阶段；
2) 缺 `ModuleId: WTHDRW3` → 卡在模块门；
3) `Authorization` 加了 `Bearer ` 前缀 → 鉴权失败（本族只认裸 token）；
4) 前缀混淆：本条是 `/wps/v2/transaction/*`，与 `/wps/member/*`（`com.tcg.gateway.to.request` 另一批 DTO）和 `/lgw/*`（`com.tcg.lgs.*`）不是同一个包，别把结论互相套用；
5) 节奏：该站对单会话敏感，`-4 -k --noproxy '*'`、单线程 ≥1.4s 间隔实测稳定，别并发。

## 后续延伸（本条只解决契约还原，不代表写面可利用）
拿到 `amount=BigDecimal` / `bankCardId=String` 后，下一步是用**合法类型**逐字段补全 DTO（缺失字段回哪个 errorCode 会产生分叉），
再判断金额/卡号/币种是否存在可自受益的篡改空间；补全过程中用 F 的 column 计数法定位还缺哪些必填键。

## 现场证据锚点（可逐字节复核）
2026-11-09 12:57~13:20 UTC，执行机 main-gray.ptr.network，`python3` + `curl 8.18.0` + `node 20.18.1`（用站点自身 `encrypt.js` 生成信封）；
工件 `/root/artex/data/tasks/133/i35623/`（`r_ORC_B_*.body` / `.hdr`、`norm.jsonl`、`results.jsonl` 含每发 md5）。
会话为现场两键降级自建的自有账号（非他人账号）；
金额只用 100 基线，余额前后 7 次回读恒 332B / `md5=54844b71b013` **零变化**（证明全程无资金动作）。