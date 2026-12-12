# /lgw/crowdfunding Jackson 绑定异常 → 零凭据 DTO 字段发现器（字段名 + 精确 Java 类型 + 枚举常量）

> 来源：task#133，finding_id=704（初版，仅类名+2 字段）与 finding_id=817 系列同源任务的本轮升级；
> finding_checks.verdict=verified，findings.status=confirmed。
> 互补条目：kb#184（Jackson 未知字段 → `(N known properties: ...)` 枚举字段清单）；
> kb#618（/wps/member/transferUpline 同根因，走 RSA/DES 信封，泄露 TransferUplineTO 的 **String** 类型）；
> kb#753 / kb#725（/wps/transaction/withdraw 门序缺陷 + WithdrawInfo 六字段）；
> kb#765（Jackson 绑定先于会话过滤器的可利用性判定矩阵）。
> 本条是 /lgw 侧、**无需信封**、且已把 oracle 用成**完整字段发现器**的版本，与上述条目按端点/结论区分。

## 一句话
向众筹两个资金写端点发 JSON 类型错配体，服务端不走统一错误包装，HTTP 400 直接吐 Jackson 原文。
把「每个候选字段传一个 JSON 对象」当成探针，据回显三态即可**在零凭据条件下逐字段穷举**资金写面 DTO
的完整契约（字段名 + 精确类型 + 枚举常量名），并用一个自建号把嵌套元素类
`com.tcg.lgs.to.LgsShoppingCartWrapperTO`（**正是 /lgw/orders/betting 的请求体 DTO**）的 13 个字段全部取出。

## 前置条件
1) **purchase：零凭据即可** —— Jackson 绑定阶段先于 session 过滤器。完全不带 `Authorization`
   （整个头不要发，不要填假值）时 `{"deviceType":"ZZZ9q7"}` 仍回 400/368B 同款枚举异常，`[]` 体回 400/247B。
   ⇒ 可无限次测绘，不消耗任何账号。
2) **initiate：需一个自建会员的裸 token**（零凭据会被 500/124B `NOT_FOUND_MERCHANT_IN_HEADER` 在业务前挡掉）。
   该站可现场降级自建，无需真实极验：
   - `PUT /wps/member/register/mobile`，信封内明文：
     `{"mobileNum":"<手机号>","countryDialingCode":"86","password":"<口令>","confirmPassword":"<口令>","geetestChallenge":"abc","geetestSeccode":"def|jordan"}`
     → `{"success":true,"value":{"customerId":...}}`（垃圾极验值即可过）
   - `POST /wps/session/login`（同款 `geetestChallenge=abc` / `geetestSeccode=def|jordan`）→ `value.token` 即裸 token
   - 建立 /lgw 会话：`POST /lgw/sessions`，体 `{"customerId":"<cid>","merchant":"<merchant>","token":"<裸token>"}` → 200 / 0 字节
3) 头族固定：
   `Merchant: <merchant>`（前端硬编码的租户头）/ `Device: web` / `Language: CN` /
   `Content-Type: application/json;charset=UTF-8` / `Authorization: <裸token>`（**不加 Bearer**）
4) **无需资金密码、无需 RSA 信封**：异常发生在 Jackson DO 绑定阶段，早于模块门与密码门。

## 三态判定法（核心方法论）
对每个候选字段发 `{"<field>":{"x":1}}` —— 传 JSON 对象，对任何非 Object 类型都必然类型不匹配：

| 回显 | 判定 |
|---|---|
| `Can not deserialize instance of <T> ... (through reference chain: <类名>["<字段>"] )` | **字段存在，类型 = T** |
| `Unrecognized field "<字段>" (Class <类名>), not marked as ignorable` | **字段不存在**（该类开 `FAIL_ON_UNKNOWN_PROPERTIES`，可放心穷举） |
| `500` 业务包装（如 `LGS_UNKNOWN_ERROR`） | 该类**关闭**了 unknown 检查，字段名不可判，需换维度 |

枚举类型另有单独泄露形态：
`Can not construct instance of <枚举类> from String value 'ZZZ9q7': value not one of declared Enum instance names`

> 记录比对提示：部分日志/过滤管道会把 `[Source: ...]` 之类展开成怪字符串（如 `Soucommand execution validation`）。
> 别被这类字样误导，判据只看 `Can not deserialize instance of` 与 `reference chain: <全限定类名>["<field>"]`。

## 还原结果一：PurchaseCrowdfundingTO —— 恰好 4 字段（写面极窄）
```
POST /lgw/crowdfunding/purchase?timestamp=<ms>      # 零凭据
```
| 字段 | 精确类型 | 探针回显 |
|---|---|---|
| `crowdfundingNum` | `java.lang.String` | 400，reference chain PurchaseCrowdfundingTO["crowdfundingNum"] |
| `betQuantity` | `java.lang.Integer` | 400/308B |
| `prizeModeId` | `java.lang.Integer` | 400 |
| `deviceType` | `com.yx.commons.device.DeviceType` | 400；传字符串假值 → 400/368B 枚举常量泄露 |

**30 个候选全部 Unrecognized**（⇒ 该类确实开着 FAIL_ON_UNKNOWN_PROPERTIES，穷举结论可信）：
`amount / betAmount / totalAmount / quantity / price / unitPrice / crowdfundingId / id / customerId /
merchant / remark / privacy / guaranteed / wrapperTOs / currentNumero / bettingSlipString / orderType /
betCartAmountSum / numbers / multiple / series / share / shares / nickName / prizeMode / gameCode /
gameId / settingGroupId / device / paymentPassword`
⇒ 不存在「第二个金额字段」这条绕过路径。

## 还原结果二：InitCrowdfundingTO —— 4 字段，但关掉了 unknown 检查
```
POST /lgw/crowdfunding/initiate?timestamp=<ms>      # 需自建会员裸 token
```
| 字段 | 精确类型 |
|---|---|
| `quantity` | `java.lang.Integer`（400/300B，reference chain InitCrowdfundingTO["quantity"]） |
| `privacy` | `java.lang.Integer` |
| `guaranteed` | `java.lang.Integer` |
| `wrapperTOs` | `java.util.ArrayList` |

该类**关闭** `FAIL_ON_UNKNOWN_PROPERTIES`：未知字段静默忽略 → 回 `500 UNKNOWN_ERROR`，字段名不可判（别误判成"不存在"）。
- `{"wrapperTOs":{}}` → 400 `Can not deserialize instance of java.util.ArrayList out of START_OBJECT token`
- `{"wrapperTOs":[[]]}` → 400 **直接给出元素类**：`Can not deserialize instance of com.tcg.lgs.to.LgsShoppingCartWrapperTO out of START_ARRAY token`

## 还原结果三：LgsShoppingCartWrapperTO —— 13 字段全类型（跨到资金记账写面）
该类**正是 `/lgw/orders/betting`（单条）与 `/lgw/orders/betting/two_side`（List 元素）的请求体 DTO**。
即：用一个自建号在众筹端点做的字段测绘，结论可直接搬到真正的下注记账接口上。

| 字段 | 精确类型 |
|---|---|
| `gameId` | `java.lang.Integer` |
| `currentNumero` | `java.lang.String` |
| `winningStop` | `java.lang.Boolean` |
| `abandoning` | `java.lang.Boolean` |
| **`betCartAmountSum`** | **`java.math.BigDecimal`** ← 决定负数/小数绕过本地余额门是否可行 |
| `chase` | `java.lang.Boolean` |
| `quickChase` | `java.lang.Boolean` |
| `device` | `com.yx.commons.device.DeviceType` |
| `orderType` | `java.lang.Integer` |
| `prizeModeId` | `java.lang.Integer` |
| `bettingSlipString` | `java.lang.String` |
| `customerId` | `java.lang.Integer` |
| `gameCode` | `java.lang.String` |

样例回显：`{"wrapperTOs":[{"betCartAmountSum":{"x":1}}]}` → 400
`Can not deserialize instance of java.math.BigDecimal out of START_OBJECT token ... LgsShoppingCartWrapperTO["betCartAmountSum"]`

另 ~40 个候选判定 NOFIELD（⇒ 无第二金额字段）：
`amount / betAmount / totalAmount / discountAmount / rebateAmount / promotionId / couponId / currency /
currencyRate / exchangeRate / betCount / stake / turnover / payAmount / actualAmount / taxAmount /
bettingContent / playId / playCode / bettingType / merchant / token / accountId / accountNo / custId /
customerNo / userId / memberId / loginId / walletId` 等。

## 对照组（证明裸异常只出现在绑定阶段，其余路径统一包装在位）
- purchase 合法类型体 → **500 / 94B** `{"success":false,"errorCode":"LGS_UNKNOWN_ERROR","message":"purchase crowdfunding not exists"}`（无类名）
- initiate 合法类型体 → **500 / 132B** `CROWDFUNDING_NOT_SUPPORT`
- initiate 空体 `{}` → **500 / 45B** `UNKNOWN_ERROR`
⇒ 247/300/308/368 字节的裸 Jackson 原文是**未捕获异常直出**，不是设计行为。

## 判据 / 证伪条件
- **命中**：HTTP 400 + 约 250~380 字节裸文本 + 含 `Can not deserialize instance of` + `reference chain: com.tcg.lgs.to.*["<field>"]`。
- **证伪**：对同一端点传错类型却得到含 `errorCode` 的统一 JSON 包装，或回显不含 `com.tcg.*` / 类名 / reference chain
  → 结论不成立或已修复，停止投入。

## 失败时的常见原因
1) 缺 `Merchant` 头 → 卡在路由/租户层，到不了 Jackson 绑定；该头是前端硬编码，可从 JS bundle 取。
2) `Authorization` 里加了 `Bearer ` 前缀 → 鉴权失败（本族只认裸 token）。
3) 没先 `POST /lgw/sessions` 桥接 → 401/无效会话（仅 initiate 需要；purchase 零凭据可打）。
4) 端点选错网关：`/wps/*` 走 `com.tcg.gateway.*` 且有 RSA/DES 信封，`/lgw/*` 才是 `com.tcg.lgs.*`；两者别混。
5) 节奏：单会话敏感，单线程 ≥1.3s 间隔实测稳定，别并发（并发易被限流/降级成通用错误）。
6) 该类关闭 unknown 检查时（如 InitCrowdfundingTO），未知字段会静默 → 500 业务包装；
   此时**只有**「已知字段传错类型」才有信息量，别把 500 当成"字段不存在"。

## 实际影响边界（实测排除夸大，务必照此定性）
- **不能指定他人账户扣账**：还原出的 `customerId:Integer` 是**死字段**。A 会话 + `body.customerId=B`
  → ACS 报错仍是 `.../bookTransactions_advanced/1357940008`（A 自己的 SAFE_BOX）；B 会话 + `customerId=A`
  → `1357970027`；`customerId=999999999` → 仍 `1357940008`。单条 betting 与 `two_side`（元素层）双向一致；
  正控 `betCartAmountSum=1` → `ACS_AVAILABLE_BALANCE_NOT_ENOUGH`（本地余额门正常）。
  ⇒ 记账严格绑定会话身份，本 oracle 不能直接换来跨账户调账。
- **众筹写面被商户开关封死**：`GET /lgw/games/plat_form_setting` → `allowCrowdfunding="0"`、
  `twoSideBettingSwitch="0"`。purchase 任意合法体恒 `500 LGS_UNKNOWN_ERROR "purchase crowdfunding not exists"`
  （编号枚举 1/2/3/5/10/100/1000 与 40 位随机串同构）；initiate 恒 `500 CROWDFUNDING_NOT_SUPPORT`；
  `betQuantity=0/-1/-100` → `ILLEGAL_PARAMETER`。余额 md5 全程未变 ⇒ 无法经众筹上分。
- **/wps/relay/GCS_walletTransfer/ 不走该 oracle**（无 Jackson 绑定面）：未知字段 → 400/108B `#921`；
  `[]` 体与 `customerId/amount` 传对象 → 400/135B `#1274 request_param_error` ⇒ 调账 DTO 无法用此法还原。

## 影响与定级
- 由「一次异常回显」（low）升级为**零凭据、可重复、可枚举的资金写面结构测绘能力**：
  无需账号即可画完 purchase 的写面契约；用一个自建号取出 `LgsShoppingCartWrapperTO` 的 13 字段与精确类型，
  显著降低负额绕过/批量下注的构造成本。
- 本轮未取得权限、未产生任何资金变动 ⇒ **medium**（不主张 critical）。

## 现场证据锚点（可逐字节复核）
2026-11-09 11:29~11:58 UTC，执行机 Linux 跳板（main-gray.ptr.network），
`python3 + curl 8.18.0 --noproxy '*' -4 -k -m 45`，单线程 ≥1.25s；
脚本 `p1.py`~`p8.py` 与每请求 `.body`/`.hdr`、`results_p1..p8.jsonl`（含每发 md5）落盘
`/root/artex/data/tasks/133/i704/`。初版（finding_id=704）工件在 `/root/artex/data/tasks/133/i34581/`。
账号均为本次现场自建（A cid=359162502 / SAFE_BOX 1357940008；B cid=359172643 / 1357970027），全程零他人数据。

## 修复建议
1) 全局异常处理器捕获 `JsonMappingException` / `InvalidFormatException` / `UnrecognizedPropertyException`，
   统一返回不含类名与字段名的通用错误码。
2) 生产环境关闭 `FAIL_ON_UNKNOWN_PROPERTIES` 的"回显细节"（该开关本身用于严格校验时也勿把异常原文吐给客户端）。
3) 把 Jackson 绑定阶段挪到会话过滤器之后（当前 purchase 绑定先于鉴权，是零凭据可测绘的根因）。