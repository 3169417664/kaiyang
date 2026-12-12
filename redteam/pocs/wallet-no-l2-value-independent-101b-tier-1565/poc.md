# wallet/no 第 2 级门「值无关」定案 + 69B/107B/101B 三档 oracle（siteCode 1565）

## 0. 一句话

`POST /hall/api/finance/pay/wallet/no/getUserInfo` 的第 2 级门「Merchant code does not match this wallet controller」是**族级**服务端绑定配置缺失，**不是**某个商户号的特例：7 个互异 `merch_agent_id`（跨 6 个渠道族）全部逐字节同档 107B。
`payplatformid` 与 `merchCode` 字符串**都不是**可用身份键——把它们当 `merchantId` 只会得到 69B / 101B，从而误判「门过不去」。

## 1. 三档判据表（只认 msg 文本，不要只认 errorCode）

| 档 | 字节 | msg | 触发条件 | 含义 |
|---|---|---|---|---|
| L1 | **69B** | 没有该商户,请联系客服配置 | merchantId 为数值型、服务端商户表无此 id | 商户不存在/未配置 |
| L2 | **107B** | Merchant code does not match this wallet controller | merchantId 为数值型且商户表存在，但未绑该钱包控制器 | **第 1 级已过**，卡族级绑定配置 |
| T | **101B** | System error, please contact customer service | merchantId **非数值**（含任意字母串） | 整数解析失败的统一异常包装 |

★ 101B 的归因用纯自造串 `notanumber_qa1` 对照坐实：与 `pgbipay`/`goubaopay` 完全同档。
★ 字节数随站变化（3723 站 L1=93B），跨站必须落 msg 文本。

## 2. 实测矩阵（18 发，每值 1 发不重放）

| 形态 | 值 | 结果 |
|---|---|---|
| merch_agent_id | 41331 cxxmpay | 200/107B L2 |
| merch_agent_id | 581329 cnybrtpay | 200/107B L2 |
| merch_agent_id | 851329 cnyyuguopay | 200/107B L2 |
| merch_agent_id | 71329 hongtupay | 200/107B L2 |
| merch_agent_id | 101329 huojianrrpay | 200/107B L2 |
| merch_agent_id（前轮） | 731329 pgbipay / 581331 goubaopay | 200/107B L2 |
| payplatformid | 1710562 / 1590566 / 1530572 / 450562 | 200/**69B** L1 |
| merchCode 字符串 | pgbipay / goubaopay | 200/**101B** T |
| 纯字母串对照 | notanumber_qa1 | 200/**101B** T |

## 3. 供料面的正确用法（零凭据）

```
GET /hall/api/finance/payplatformlistV3?payplatformid=<渠道 paymentid>&payCurrency=CNY&payKind=1
  ← 路径【不带】pay/ 段；带 pay/ 的 POST 是 95B/41050 middleware 身份门
→ 200, data.list 为「多渠道 × 多商户」组合数组（单条 query 可回 2~32 条）
→ 商户身份键 = data.list[].merch_agent_id；data.list[].payplatformid 是组合 ID，不是商户号
```

6 条 query（540187/570187/780187/750187/630187/750189）+ 历史 2 条（900189/600187）去重后共观测到 **13 个商户**：
101329 huojianrrpay、851329 cnyyuguopay、71329 hongtupay、131331 wangdapay、131329 hongli243pay、101333 zhongdapay、1841329 cnyguanlanpay、581329 cnybrtpay、731329 pgbipay、1781329 cnydamayi2pay、701331 mfpay、41331 cxxmpay、581331 goubaopay。

## 4. 收益边界（别把它当资金通道）

- 第 2 级之后**没有**任何业务 JSON：18 发全 `errorCode=41050`、`data=null`，无 balance / amounts / buyUrl / 钱包地址 / 订单号 / 他人标识。
- 写面 `wallet/no/buy` 在本轮**未补发**（预声明：仅当某值越过第 2 级才补），`amount` 保持 "0"，未改动任何资金。
- 因此本族在本站的价值只有一个：**匿名可用的商户存在性 oracle**（69B vs 107B）。零凭据无法越过绑定门。

## 5. 别再走的弯路（负面情报）

1. 别再用 `payplatformid` 当 `merchantId` 试——4 个不同值全落 69B，会得出"门过不去"的错误结论。
2. 别再用 `merchCode` 字符串（pgbipay/goubaopay 等）当 `merchantId`——恒 101B 类型档，不携带任何门位信息。
3. 别指望换更多商户号能翻档：7 个互异商户跨 6 个渠道族全部同档 107B，梯度为零。
4. 别把绑定门当验签门：`buy` 的错签与正签逐字节同档，绑定门在验签之前，公开泄露的 sign_key 在本族无收益。

## 6. 证伪条件

- 任一 `merch_agent_id` 复打回落 69B → "商户存在"判定降级为瞬时波动；
- 任一 `merch_agent_id` 返回 107B 以外的 msg（含 code:1）→ 族级绑定缺失失效，须立即上报；
- 纯字母串复打返回 69B/107B → 101B=类型档的归因失效；
- `payplatformid` 某值返回 107B → "payplatformid 不是身份键"失效。

## 7. 复现产物

`/root/artex/data/tasks/154/walletno2/`：`ch.py`（A 态信道）、`p1_supply.py/json`（6 发供料）、`p2_decisive.py/json`（11 发决定性）、`p3_ctrl.py/json`（101B 对照）、`FINAL_TABLE.md`。总发 18，间隔 ≥2.2s，逐字可重放。