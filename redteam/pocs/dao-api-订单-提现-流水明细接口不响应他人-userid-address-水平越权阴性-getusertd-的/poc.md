# 阴性结论：dao-api 明细接口无水平越权

目标：https://dao-api.alphastructbsc.com（自研 Web3 DApp 后端，X-APP-TOKEN 会话）

## 已否证的路线（不要再重复）
1. `/app/order/findOrderPage`（CfOrder 全字段：userId/address/txHash/orderStatus/goodsId/page/size）
   - 传他人 `userId=3054/3482/3493`、他人 `address`、`userId=999999999`、`size=100000`，全部 `{"size":N,"total":0,"rows":[],"start":0}`。
2. `/app/withdrawRecord/findWithdrawRecordPage`（WithdrawPageReqVo：status 必填、userId、toAddress、id、startTime/endTime、page/size）
   - status = 缺省 / "" / "0" / "1" / "-1" / "all" / "ALL" / "pending" / "success"，各配 noUid 与 `userId=3054`，18 个组合全部 total=0。空 body 也 total=0（不报参数缺失）。
3. `/app/assetsRecord/assets-rec`（会员资产流水分页查找条件：userId/address/dealCode/income/startDatetime/endDatetime/page/size）
   - dealCode = 缺省 / "" / "all" / "0" / "1" 与 userId=3054 组合全部 total=0。
4. `/app/users/getUserTD` 的 `userId` 字段（ZyCfReqVo 含 userId）
   - `{types:1|2|3, userId:3054}` → total=0；`{types:0, userId:3054}` → total=1371（userId 被丢弃，返回全站）。
   - 结论：getUserTD 的水平越权仅来自 `types=0` 丢弃用户维度 where（另有正向条目），userId 不能用于定向读他人团队。
5. `/app/assetsRecord/top-reward-statistics` 无参 → 只返回全平台分红等级配置（levelConfigs 含 topReward 30763.9624/20509.3082）与三个自身统计 0，无用户维度数据。

## 数据基线（可作对账参照）
getUserTD `{"types":0,"page":1,"size":100000}` → total=1371、rows=1371、去重地址 1371；
orderAmount>0 801 条、总和 273800.0、最大 14500.0；teamAmount>0 314 条、总和 1826400.0；
uid 3054 = 0xaAa1210ae6ABbf5a98672D41F737B850e5A38324，rankId=3，orderAmount=14500，teamAmount=258400，teamNum=1327。
orderAmount 总和与 2026-11-09 记录完全一致 → 聚合数据真实。

## 残留不确定（复测时要先解决）
自注册会话没有任何订单/提现/流水明细，无法做正向对照，因此无法区分「后端用会话主体强制覆盖 userId」还是「按 userId 查询但该用户明细为空」。若后续拿到一个真实有明细的会话，用同一矩阵（他人 userId / 自己 userId / bogus userId 三态）重测即可定论。