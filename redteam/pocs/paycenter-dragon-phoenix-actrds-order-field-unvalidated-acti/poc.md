# /dragon/phoenix/{siteCode} 建单叶：客户端 actRds 原样落库订单 activeRewardDetails（活动奖励选择零服务端校验）

> 来源：task#194 / finding_id=2700（verified / confirmed），2026-11-12，ARTEX 执行机直连 https://js.pk177.win（siteCode 2860）。全程只用自建测试账号，零真实付款、未打开任何第三方收银台 URL。记录内账号标识与凭据均已脱敏。
>
> 归类说明：本质是 mass-assignment / 客户端可控订单字段（对象绑定校验缺失）。kb 工具的分类枚举里没有 business-logic / object binding，按「某产品逐条审计结论」落在 app-audit。

## 一句话

充值建单叶 `GET /dragon/phoenix/{siteCode}` 接收 `actId` / `actRId` / `actRds` 三个活动 query 参数。`actRds` 是一段**客户端自备的 JSON**（形如 `{"rewardList":[{"aId":882,"r":30}]}`），服务端不做任何校验、也不按 `actId` 回查活动规则表，把它**逐字节**写进订单的 `activeRewardDetails` 字段。客户端因此可以自选活动号与奖励倍数（实测提交规则表里不存在的 `r=9999` 也原样接受）。但 `giftAmount` 恒为 `"0"`、余额零变动，资金链路未打通，故定 medium。

## 与既有条目的分工（先读，别重复推导）

- **kb#27414**：同一入口 `/dragon/phoenix/{siteCode}`、同一条 ORDER17 签名口径。那条讲 **signKey 硬编码于公开前端 → 任意金额自签建单**；本条的建单能力直接复用它。本条新增的是**建单请求里 act* 三参数的对象绑定行为**。
- **kb#27999**：同一入口的阴性情报 —— `status` / `payedtime` / `pay_kind` / `order_type` / `realAmount` 等**订单初始状态键**注入被全部丢弃。**不要混为一谈**：该入口并非「所有额外键都丢」，`actId`/`actRId`/`actRds` 会被绑定，且 `actRds` 的**内容是客户端自由 JSON**。
- **kb#783**：同族 `/hall/api/active/*` 的**活动规则表**只读面（零凭据）。判据 ③ 需要用它拿到「规则表该档允许多少倍」作为对照基线。

## 前置条件

1. 一枚本站**普通会员 session_key**（自建账号；本实例 `accountType=2`，非游客）。作 query 的 `tk` 与回读的 `token`。
2. **ORDER17 固定键序 MD5 签名**，`signKey` 从公开前端 chunk **现取**（随构建轮换，勿抄历史值）。
3. 可建单的渠道三元组 `paytype` / `payplatformid` / `merchCode`（从 `payplatformlistV3` 明文 JSON 现取）。**渠道会变**：本批实测 `1380188 / 90566 / pkrtarsphonepay`，与 kb#27414 那批的 `1320188 / 3090562 / walletpkrpay` 已不同。
4. 金额不低于该渠道下限（本实例 ≥ 100 PKR；低于下限回 `312016`）。
5. 网络：**必须 `curl -sk --noproxy '*' --http2` 直连**（该域对平台代理常 TLS 握手失败，是最常见的全阴性假结论）；串行发包，间隔 ≥3s。

## 请求结构（关键：act* 三参数）

```http
GET /dragon/phoenix/2860?username=<uid>&amount=100&paytype=1380188&payplatformid=90566
  &time=<10位秒>&currencyCode=PKR&merchCode=pkrtarsphonepay&mobilePhone=03001234567
  &siteCode=2860&source=web&version=5&pnt=NORMAL&mr=0&tk=<session_key>&fp=<fp>
  &xDevice=0-1&ld=<uuid>&rn=<16hex>&payEntryId=103003000&cut=1&webUrl=js.pk177.win
  &signKey=<末4位>&webVersion=<13位ms>&channelType=
  &actId=882&actRId=1&actRds=%7B%22rewardList%22%3A%5B%7B%22aId%22%3A882%2C%22r%22%3A30%7D%5D%7D
  &sign=<ORDER17 md5>
Host: js.pk177.win
siteCode: 2860
domain: pk177.win
currency: PKR
language: en
platformType: web
x-data-mode: plain
```

要点：

- `actRds` 必须 **URL 编码**后提交：解码后为 `{"rewardList":[{"aId":882,"r":30}]}`。
- `actId` / `actRId` / `actRds` 三者一起出现才落库；只带 `actId` 不带 `actRds` 时字段为空（判据 ②）。
- 签名口径见 kb#27414：`md5(按固定数组序过滤空值后的 k=v & 拼接 + "&key=" + 完整32位signKey)`。ORDER17 只覆盖 16 个业务键（`username,amount,paytype,payplatformid,time,platformId,gameId,currencyCode,mobilePhone,email,cardNumber,cardPassword,networkMerch,bankCode,bankName,merchCode`），**不含 act\***。
- query 里第 4 位键的真名是 6 字节 ASCII `source`（`73 6f 75 72 63 65`），值 `web`。历史记录/终端显示层常把它替换成长英文串（形如 `soucommand execution validation`），**照抄必落 314014**。
- `time` 用 10 位秒；`webVersion` 是 13 位毫秒戳，不参与签名。

## 步骤与单变量矩阵

### 0) 会话自证（1 发）

```http
POST /hall/api/member/v2/user/info HTTP/2
Host: js.pk177.win
token: <session_key>
x-data-mode: json_cipher
k2: <md5(session_key+uid)[:16]>

{"encryptString":"<AES-128-CBC/ZeroPadding, IV=5421698523412578, 明文 {}>"}
```

期望：`200 / 321B / x-env-go-biz-member-center-v2:0 / {"code":1,"data":{"basic":{"accountType":2}}}`。游客态会让活动参数路径无声失败，必须先过这一发。

### 1) 五发建单 + 六发回读

| 编号 | query 里的 act* | 期望 `activeRewardDetails` | `giftAmount` |
|---|---|---|---|
| B0 基线 | 无 | `""` | `"0"` |
| A1 | `actId=882&actRId=1&actRds={"rewardList":[{"aId":882,"r":30}]}` | `{"rewardList":[{"aId":882,"r":30}]}` | `"0"` |
| A2 | `actId=871&r=6` | `{"rewardList":[{"aId":871,"r":6}]}` | `"0"` |
| A3 | `actId=882` 但 `r=9999`（规则表该档只有 30） | `{"rewardList":[{"aId":882,"r":9999}]}` | `"0"` |
| A4 | `actId=879&r=3` | `{"rewardList":[{"aId":879,"r":3}]}` | `"0"` |
| A5 对照 | `actId=882`，**完全不带 actRds** | `""` | `"0"` |

建单成功判据：`HTTP/2 200 / ~466B / data.code=="0" / success=true`，`orderNo`（21 位）与 `outTradeNo` 均非空，响应头带 `x-env-paycenter-main: 0`。

回读：

```http
POST /hall/api/finance/pay/orderInfo HTTP/2
Host: js.pk177.win
token: <session_key>
x-data-mode: json_cipher
k2: <md5(session_key+uid)[:16]>

{"encryptString":"<AES-128-CBC/PKCS7, IV=5421698523412578, 明文 {\"order_no\":\"<orderNo>\"}>"}
```

键名是**下划线 `order_no`**（`orderInfoV2` 才是驼峰 `orderNo`），写错会回解析异常。

六单共同项：`giftAmount:"0"`、`giftDealType:11100`、`realAmount:"100"`、`status:1` / `status_name:"Wait to pay"`、`rewardDetailsSwitch:0`。

## 判据（决定性，三条缺一不可）

1. **字面命中**：注入单的 `activeRewardDetails` 非空，且与提交的 `actRds` **逐字节一致**；基线单（B0）与不带 `actRds` 的单（A5）为空。
2. **归因对照**（排除「服务端按 actId 回查活动表生成」）：A5 带 `actId=882` 却不带 `actRds` 时字段为空。若字段由服务端生成，带 `actId` 就该出值 ⇒ 该字段是**客户端入参直写**，不是服务端计算产物。
3. **零校验证据**：活动规则表（同任务 server-side 实测：882→30、871→6、879→3）对 882 只定义 `r=30`，而客户端提交 `r=9999` 被原样落库，**未裁剪、未拒绝、未重算**（相当于规则表上限的 333 倍）。

## 影响边界（严格，不夸大）

- 成立：订单创建入口对 `actRds` 这一客户端 JSON **零校验直写**订单表字段，客户端可决定活动号与奖励倍数的落库值（含超出规则表两个数量级的值）。
- 未成立：`giftAmount` 不受该字段影响（六单全 `"0"`）；没有余额跃迁；**未验证任何下游结算/兑奖/客服补单链路会消费 `activeRewardDetails`**。`rewardDetailsSwitch=0`（展示开关关闭）。
- 因此只定 **medium**，不主张资金影响。要升级必须找到实际消费该字段并产生余额变动的写叶（见证伪条件）。

## 失败时的常见原因

1. **走代理**：该域对平台代理 TLS 握手失败（rc=35）→ 全阴性。必须 `--noproxy '*'`。
2. **signKey 抄历史值/被截断**：`data.code="314014"` + `Parameter signature verification failed`。每次从公开 chunk 现取。
3. **第 4 位键照抄被污染的显示串**：真名 `source`，值 `web`。
4. **`time` 用了毫秒**：签名按 10 位秒；13 位毫秒落 `312005` 一类错误。
5. **金额低于渠道下限**：`312016`（本实例 100 PKR），与签名无关。
6. **`actRds` 未 URL 编码 / 被截断**：服务端收不到完整对象 → 字段为空，看起来像「服务端不接收」。按上面的 `%7B%22...` 形式提交。
7. **只带 `actId` 不带 `actRds`**：字段必为空 —— 这是设计的对照，不是漏洞未触发。
8. **回读用错键名/信封**：`orderInfo` 用 `order_no` + json_cipher；`orderInfoV2` 用 `orderNo`。明文 JSON 会回解析异常。
9. **把 kb#27999 的结论套过来**：那条证明订单初始状态键（status/payedtime/...）被丢弃，**不适用于 act\***。

## 待补 / 证伪条件（写死，别外推）

1. 待补：单发「只改 `actRds` 而不重算 sign」的对照，直接验证签名是否覆盖 act\* 参数（据 ORDER17 键序表推断不覆盖，但本批每一发都重算了 sign，未做该对照）。
2. 若后续任一发回读中 `giftAmount != "0"`，或出现不带 `actRds` 却 `activeRewardDetails` 非空的订单 → 判据 ①② 需重写。
3. 若找到消费 `activeRewardDetails` 的结算 / 兑奖 / 客服补单叶并被实际触发产生余额变动 → 立即升 high/critical 并重开本链。
4. 若服务端在活动有效期内对 `r` 做规则表裁剪（本实例 `9999` 未被裁剪，反向）。

## 复用清单（换站只需改这些）

`API 域名`（只打 `js.<主站域>` 同后端网关，响应带 `x-env-paycenter-main`）/ `siteCode` / `paytype` / `payplatformid` / `merchCode` / `currencyCode` / `signKey`（现取）/ `actId`（从该站活动面取真实值）。
同族判定：响应头带 `x-env-paycenter-main` / `x-env-apisix`，前端为 cocos lobby Vite chunk，登录后拿 `session_key`。