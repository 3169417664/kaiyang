# 免钱包族 wallet/no @ siteCode 1565 —— 两级商户门 + 匿名商户 ID 存在性 oracle + 门序实测

> 本条与 siteCode 3723 实例（kb#1097）同机制，差别是**第 1 级门字节数随站变化**和**门序探针结论**；跨站复用时按 msg 文本判门。

## 0. 一句话结论

零凭据（请求头 `token` 字段**整字段删除**）状态下，`/hall/api/finance/pay/wallet/no/{getUserInfo,buy}` 仍被 finance-center 受理并执行到业务门判定层（handler 级认证 fail-open）。
该族是**两级串联门**：

| 级 | 回显 | 触发条件 | 能否客户端越过 |
|---|---|---|---|
| 第 1 级 | `200/69B {"errorCode":41050,"code":0,"msg":"没有该商户,请联系客服配置"}` | body 的 `merchantId` 值在服务端不存在/未配置 | 换成真实 `merch_agent_id` 即越过 |
| 第 2 级 | `200/107B {"errorCode":41050,"code":0,"msg":"Merchant code does not match this wallet controller"}` | 商户存在，但「商户 ↔ 钱包控制器」绑定未在服务端配置 | 客户端参数不可自证，未打通 |

⇒ 第 1 级**不是身份门**，是 `merchantId` **值**驱动的商户存在性/值域门 → **匿名可用的商户 ID 存在性 oracle**（69B vs 107B）。
⇒ 两级门之后**无任何业务 JSON**（无 balance / amounts / buyUrl / 钱包地址 / 订单号）→ medium，不是 high。

## 1. 前置条件（缺一不可）

1. **同后端网关域**，不是主站前端域：只有网关域响应带 `X-Env-Go-Biz-Finance-Center: 0`；主站前端域 `/hall/api/*` 回 SPA 404（假阴性）。
2. **A 态 = 请求头 `token` 字段整字段删除**。不填空值、不填随机值——随机假 token 会被网关 `410099「当前设备已被登出」` 拦在业务层之前，得不出门态结论。
3. **chipher 信道**：`AES-128-CBC` + `ZeroPadding`（不是 PKCS7）+ 裸 base64；
   `k1 = md5(t + md5(t))[2:18]`（16 字符 hex 当字节用）；`IV = "5421698523412578"`；
   `x-data-mode: chipher` + `content-type: text/plain`。`t` = 匿名 `POST /hall/api/gohal/getSysInfo {}` 下发的公开游客 token，**仅用于本地派生密钥，不作为身份提交**。
4. **完整设备头族**：`siteCode:1565` / `domain` / `platformType:5` / `currency:CNY` / `language:zh-CN` + `x-object-id` / `x-request-id` / `timestamp` / `browserfingerid` / `x-version` / `nonce`。换站从该站前端任一 XHR 整套复制，不要手搓；缺 `content-type` 会退化成「参数异常」假阴性。
5. **直连**：`requests` 用 `sess.trust_env=False`，`curl` 加 `--noproxy '*'`。走平台/系统代理是本族最常见假阴性。
6. **sign_key**（32 hex，站点静态桶零凭据可取，末 4 位用于 buy 的 `Sign-key` 头）+ 签名 = Object.keys 字典序 → `k=v` 用 `&` 拼 → 末尾追加 `&key=<sign_key>` → md5。

## 2. 基线三档（先标定再采信，排除"统一伪造 200"）

| 档 | 请求 | 回显 |
|---|---|---|
| b0 活性档 | `POST /hall/api/gohal/getSysInfo`（plain `{}`） | `200 / 7858B`，`code:1`，`data.token=<guest token>`，带 `X-Env-Go-Biz-Gohal-Server: 0` |
| b1 阳性档 | `GET /hall/api/lobby/finance/getSiteGuaranteeRule` | `200 / 217B`，`code:1 success` |
| b2 **未挂载档** | `POST /hall/api/finance/pay/wallet/no/qaRndWno7z`（chipher `{}`） | `404 / 9B "Not Found"`，**无任何 X-Env 头** |

三档字节级分离 ⇒ 该命名空间**逐 action 差异化挂载**，排除「任何路径都回业务 JSON」的统一伪造，后面的 69B/107B 差异才是真实门态。

## 3. 真值供料面（零凭据可读，路径不带 `pay/` 段）

```
GET /hall/api/finance/payplatformlistV3?payplatformid=900189&payCurrency=CNY&payKind=1
→ 200 / 5464B，X-Env-Go-Biz-Finance-Center: 0
data.list[0] = {"merch_agent_id":731329,"merchCode":"pgbipay","payplatformid":1710562,
                "paymentid":900189,"channelCode":"0000","openWay":5}
data.url = "<第三方收银台 submit 地址>"（仅作字段值记录，按约束 out-of-scope，不访问）

对照渠道：payplatformid=600187 → 200 / 74668B
data.list[0] = {"merch_agent_id":581331,"merchCode":"goubaopay","payplatformid":1590566,"channelCode":"11"}
```

⇒ 值随渠道变化，非固定回显；直接取 `data.list[0].merch_agent_id` 作第 1 级门的钥匙。

★ **前缀陷阱**：`GET /hall/api/finance/payplatformlistV3`（**无** `pay/`）→ 业务层回真值；
带 `pay/` 段的 `POST` → `200/95B {"errorCode":41050,"msg":"您的账号无权限"}` = `pay/` 前缀 middleware 身份门（门在 body 解析之前）。

## 4. 读面四态单变量（`getUserInfo`）

`body = {siteCode, merchantMemberNo, merchantId, time, sign}`，头 `UserId: 298893814`，同一份 headers/同一套自签，**只改一个值**：

| 轮次 | 变量 | 回显 | 含义 |
|---|---|---|---|
| g0 | 空体 `{}` | `200 / 60B` `{"errorCode":41050,"code":0,"msg":"null"}` | 缺键基线（不算门） |
| g1 | `merchantId="900189"`（paymentid 占位值） | `200 / 69B`「没有该商户,请联系客服配置」 | 第 1 级门：商户不存在/未配置 |
| g2 | `merchantId="731329"`（第 3 节自取真值） | `200 / 107B`「Merchant code does not match this wallet controller」 | **第 1 级门已被真实越过**，落到第 2 级绑定门 |
| g3 | g2 + `merchantMemberNo="999999999"`（不存在会员） | `200 / 107B`，与 g2 **逐字节同档**（仅 time 变） | 会员身份键在绑定门之前完全未被消费 ⇒ **无 IDOR 梯度** |
| g4 | `merchantId="581331"`（第二渠道真值） | `200 / 107B` 同句 | 第 2 级是**族级**服务端配置缺失，非单商户特例 |

## 5. 写面同型 + 门序实测（`buy`，`amount` 恒 `"0"`，未发起任何真实充值）

`body = {siteCode, merchantId, time, userId, amount:"0"}` + `sign`；额外头 `UserId` / `Sign-key: <sign_key 末4位>` / `Web-Version`。

| 轮次 | 变量 | 回显 |
|---|---|---|
| w1 | `merchantId="900189"` 正签 | `200 / 69B`「没有该商户」 |
| w2 | `merchantId="731329"` 正签 | `200 / 107B`「Merchant code does not match…」 |
| w3 | `merchantId="731329"` **错签（sign=32 个 0）** | `200 / 107B`，与 w2 **逐字节同档** |

⇒ **绑定门在可观测意义上先于验签**：公开泄露的 `sign_key` 无法用于越过第 2 级门，签名不是本族的判别边界。
⇒ 对比另一族 `/top/v2/submit/wopen`（错签 25761B「Data verification error」vs 正签 25805B「Merchant data is empty」）→ **两个网关门序不同**。
**迁移用法**：任何「签名 + 商户/身份」双门接口，先发 1 发错签探针（结构同正签、仅 `sign` 置 32 个 0）；若错签与正签同响应，说明前面还有更靠前的业务门，自签投入无收益。

## 6. 旁支复核（避免混判）

| 编号 | 请求 | 回显 | 结论 |
|---|---|---|---|
| x1 | `POST /hall/api/finance/pay/walletMoneyRanges`（chipher `{}`） | `200 / 128B` `code:1` `data={"pay_icon":"","money_btns":null}` | 已挂载但返回 guest 空配置，**无任何金额区间真值** |
| x2 | `POST /pay/wallet/no/getUserInfo`（plain `{}`，根路径无 `/hall`） | `200 / 97B`，`X-Env-paycenter-main: 0`，`{"code":311008,"msg":"System error, please contact customer service"}` | 另一套 paycenter 通道，与 `/hall` 链无关，不要混判 |

## 7. 判据表（只看 `msg` + 字节数，**不要只看 errorCode**）

```
404 / 9B     "Not Found"，无 X-Env                 → 路由未挂载（阴性对照）
200 / 60B    msg:"null"                            → 空体缺键基线
200 / 69B    「没有该商户,请联系客服配置」            → 第 1 级门：该 merchantId 不存在/未配置
200 / 107B   「Merchant code does not match this wallet controller」→ 第 1 级已过、第 2 级绑定门
200 / 95B    「您的账号无权限」（仅带 pay/ 段的 POST）→ pay/ 前缀 middleware 身份门
200 / 128B   code:1 pay_icon/money_btns            → 旁支空配置，非业务真值
200 / 5464B  chipher（data.list）                   → 真值供料面
200 / 97B    code:311008（根路径 /pay/…）            → 另一 paycenter 通道
```

★ `41050` 在本族被多个层次复用（middleware 身份门 / 第 1 级商户门 / 第 2 级绑定门），必须落在 `msg` 文本上。
★ **第 1 级门字节数随站变化**：siteCode 1565 = **69B**，siteCode 3723 = **93B**（kb#1097）。同一句中文文案，长度差来自 `time`/`siteCode` 序列化。**跨站不要写死字节数**。

## 8. 失败时的常见原因（按概率）

1. 打了主站前端域 → `/hall/api/*` 回 SPA 404，误判"接口不存在"。必须用同后端网关域。
2. 带了随机假 token → `410099「当前设备已被登出」`，压根没进业务层。要测门态就**整字段删除** token 头。
3. 把 `channelId` / `payplatformid` 当 `merchantId` → 回落 69B「没有该商户」，误判"门过不去"。正确值是 `merch_agent_id`。
4. 取真值用了带 `pay/` 的路径 → 95B `41050「您的账号无权限」` middleware 门。
5. chipher 用了 PKCS7 或忘了 ZeroPadding → 解不出明文/「解析包异常」，是载体层失败，不等于门没挂。
6. 缺 `content-type` 或设备头族 → 退化成「参数异常」假阴性。
7. 只看 `errorCode` → 41050 多层复用，必被误导。
8. 只测一种 body 形态 → 必须做单变量（空体/占位/真值/第二真值/假 memberNo）才能排除"参数偶然命中"。
9. 期望越过两级门就拿数据 → 不会。第 2 级之后无 buyUrl/amounts/订单，别把 oracle 当资金通道。
10. 用流量采集通道判定 → 本类请求若走 `requests` 直连（关代理）则平台侧无 traffic 记录，`traffic_search` 返回无匹配**不代表未发生**，要以本地落盘原文为准。

## 9. 影响边界与提级点（严格）

**已证**
1. 认证前置门缺失（handler 级 fail-open）：完全无会话、无票据、token 头整字段删除的匿名状态即被 finance-center 受理并执行到业务门判定层，返回逐 action 差异化的真实业务错误文案；同前缀随机 action 404/9B，排除统一伪造。
2. 匿名可用商户 ID 存在性 oracle：同一头族 + 同一套自签，仅改 body 的 `merchantId` 值即可稳定区分「商户不存在/未配置」(69B) 与「商户存在但绑定未配置」(107B)；配合同样零凭据的 `payplatformlistV3`（逐渠道返回 `merch_agent_id`/`merchCode`/`payplatformid`），可低成本测绘站点已配置的全部支付商户。
3. 签名机制在本族不构成有效判别边界（错签与正签同响应），前端 `sign_key` 泄露在本族无额外增益，真正的门是服务端配置。

**未达成（如实声明）**
- 两级门之后**未回吐任何业务 JSON**：无 balance、无 amounts、无 buyUrl、无钱包地址、无订单号、无他人标识；全部 `errorCode 41050`、`data` 为空。
- 未取得会话、未提权、未做任何写操作（`amount` 恒 `"0"`，未建单/绑卡/充值/改余额）；未访问任何第三方支付域；不遍历 `merchantId` 值域；不跨 siteCode。

**回访提级点（最高优先级）**
- `getUserInfo` 在绑定门之前**完全不消费** `merchantMemberNo`（g3 逐字节同档）。一旦运维补齐第 2 级绑定配置，此端点将直接变成「**零凭据按 merchantMemberNo 读任意会员钱包信息**」的 IDOR。发现真值返回 `code:1` 时立即提级并停投。

## 10. 证伪条件（满足任一即需重判）

1. 任意 `merchantId`（含随机长串）均同一档 →「值驱动门」作废。
2. 真值复打回落 69B → 分叉降级为瞬时配置波动。
3. 错签复打与正签不同档 →「绑定门先于验签」作废。
4. 服务端为 `wallet/no` 补挂身份门（A 态改回 410099 / 试玩门）→「A 态可达第 1 级」作废。
5. 某次重放回吐 `code:1` + balance/buyUrl → 立即提级 critical 并停投。

## 11. 复现产物

15 发，间隔 ≥2.2s，逐发原文落盘（脚本 + JSON 可逐字重放）：
`{ch.py, p1_baseline, p2_merchant, p3_getuserinfo, p4_buy_branch, p5_badsign, p6_merch2}.py/.json` 与 `FINAL_TABLE.md`。