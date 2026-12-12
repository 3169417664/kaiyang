# 赔率可控性判型（i3385 实测，负面/未决）

## 1. 结论
- 封盘窗内 `/PlaceBet/Loaddata` 与 `/PlaceBet/Refreshodds` 恒定 `200 / 11B / {"State":2}`，**没有任何 data 对象、没有任何 Odds 键**。
- 追加 `odds=99`、`Odds=99`、`quarter=99`、`installments=2026319`、`install=2026318/2026320/2099999` 全部逐字节不变（`cmp` 相同）。
- 即：**盘面不下发时，这两个接口对外部入参零敏感**；「赔率可被入参控制」在封盘窗内不可判，属未决而非已否证。
- `Confirmbet` 带 `betdata[0][Odds]=99` 向已开奖期 2026318 提交 → `{"succeed":0,"msg":"已经关盘!","betList":[],"State":3}`；同会话余额 320，排除余额因素，拒单原因是 State=3。

## 2. 前端旁证（离线）
`i2986/betlist.js` 与 `i3123/layout.min.js` 的 `GetQueryOdds()` 请求体只有
`itype / settingCode / midCode / isTmb / oddstype / lotteryType / install / R(Math.random)` —— 全文**没有 odds/Odds 字段**，前端本就没打算让服务端按入参算赔率。
`currentPk.State!=1` 时前端一律改走 `/PlaceBet/noinst`；但本盘实测 `/PlaceBet/noinst?lotteryType=NMCHK6` = **404/0B**，该分支未部署。

## 3. 可复用探测物
`GET /PlaceBet/GetCurrentInstall?lotteryType=<模板码>`：200 且直接回 `State/Installments`，不存在的码回 `State:4` 而非 404，是**免盘面的开窗探针**。
12 个模板码实测：PK10=751963/State:3、GXK10=202025140/State:3，其余 10 个（SSC/KL10/11X5/BINGO/BJL/HBSSC/KTQP/SXQP/FANTXL/NN）=State:4。

## 4. 开窗时机
每日一期，LotteryTime=21:30 CST 开奖；休市窗从 21:30 CST 起持续到次日白天开盘。本次 20:27-21:00Z（=04:27-05:00 CST）全在窗内，故零开窗。

## 5. 下轮判赔率的正确做法
在上面的开窗探针出一个 `State:1` 之后，用该彩种盘面真实 KeyCode/Odds 基线，提交 **Odds=99 + Amount=1** 的 Confirmbet（期号取该开盘期），成功后立刻 `getUncheckBetList` / `getBetChecked` 读回落库 Odds：落 99 = 注单赔率可篡改（返奖额可放大）；落真值 = 赔率面不可控。