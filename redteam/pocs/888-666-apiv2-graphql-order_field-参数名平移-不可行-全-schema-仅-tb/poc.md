# 结论：order_field 参数名平移不可行（证伪）

## 离线 schema 事实（975 types）
- 语义为排序且类型为 **String** 的入参全库只有 `TeamBonusSystemRecordInputObj.order_field`（即已知注入点）。
- 其余 12 个报表/记录 input 的 `order_field` 均为**枚举**：TeamProductReportPageOrderEnum、LotterySeekPlanPageOrderEnum、BalanceLogOrderEnum、RechargeWithdrawRecordOrderEnum、TransferRecordPageOrderEnum、TeamCryptocurrencyReportPageOrderEnum、TeamPersonalProductReportPageOrderEnum、ThirdPartRealPersonReportPageOrderEnum、PersonalLotteryGameRecordOrderEnum；方向参数为 `OrderByTypeEnum{Asc,Desc}`。
- Query/Mutation 根无 order/column 型 String 入参。不存在 order_by/sort/orderField/order_column/direction/by/field 的替代名。

## 线上矩阵（888.dsyule58.com/APIV2/GraphQL，普通 token）
| 形态 | 结果 |
|---|---|
| tbsr + order_field（基线） | 403/881B md5 296c04fb |
| tbsr + ORDER_FIELD | 403/881B（大小写不敏感） |
| tbsr + orderField | 200 schema 错误 "not defined by type TeamBonusSystemRecordInputObj" |
| 查询体内联 \u006frder_field | 403/881B（WAF 解码 unicode） |
| variables 内 \u006f 转义键 / 明文键 | 均 403/881B（变量同样被检） |
| JSON 重复 query 键（两种顺序） | 均 403/881B |
| Content-Type text/plain / form-urlencoded | 均 403/881B |
| tbsr 仅 order_type:Asc（无 order_field） | 200 total=22 → 规则为 tbsr+order_field 共现 |
| team_product_record_page(order_field:TotalBetBalance) | 200 total=22 → order_field 单独不触发 |
| team_product_record_page / lottery_seek_plan_page 传 case when 字符串 | 200 "Expected type ...OrderEnum, found ..." → 强枚举强校验 |
| tbsr user_account 带引号/AND/OR | 403（另一层 1670B SQLi WAF 页）；`qa233637"` → 10084 账号输入错误 |
| team_product_record_page user_percent "abc" / "0 OR 1>0" | 10005 传入参数错误（数值白名单）；"0 OR 1=1"→403/1670B |

## 可复用观测
1. 两层 403：881B（tbsr+order_field 与 select/sleep 等关键词）和 1670B（SQLi 元字符/`OR 1=1` 签名；签名不覆盖 `OR 1>0`）。
2. tbsr.user_account 与 TeamProductReportPage.user_percent 都在应用层做格式/数值校验，不是注入面。

## 判据
只有在「同一 PHP 函数被另一 String 入参名调用」时平移才可能成立；本 schema 不存在该入参，故证伪。