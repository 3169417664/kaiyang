# test-officialauth.devadcs01.top 端点级权限点矩阵（阴性封线）

## 结论
该 host（与 test-officialadmin.devadcs01.top 为同一部署，两份 api-docs md5 全同）的 /admin-api/** 微服务：
- 匿名态：22 个 /admin-api/system/** 端点一律 code:10 login.token.invalid（网关统一登录态门控，39B）；
- 登录态：持任一门户 JWT（ops/test/dev/finance/daliang 等 Test123456）可读 22 类业务数据；
- 细粒度权限点：config/getConfigByKey、config/getConfigByKeys、operlog/getOperLogPage 恒 code:1004「没有权限」；
- 免登录例外：/admin-api/auth/sso/metrics 匿名 code:0（237B ticket 校验统计）、/admin-api/auth/v1/user/logout 匿名 code:0（43B，无副作用）。
- 资金三端点 /admin-api/system/userBalance/freeze|unfreeze|deductFromFrozen：带 header `token` 时进独立校验器返回 code:10「非法token」（与主网关文案不同），其 DTO 只含 userId/amount/orderId/orderNo/remark，无 token 字段，疑似独立签名分支。

## 持门户 JWT 的 code:0 数据面（22 个 system 端点）
advertiseSupermarket/getAdvertiseSupermarketPage(total 21)、advertisePlan/getAdvertisePlanPage(total 18)、getAdvertiseLocationAndDatePage(12)、common/appDownBox(29774B App 下拉)、materialLibrary 系列、message/queryPage|unreadList|unreadCount、user/getUserDetail、userBalance/getUserBalance、user/adManager、menu/getPermissionInfo(1044B)、media/img_url、media/download_url、agentAdvertise options、common/getDownBoxByType、advertisePlan/getAuditLog、user/completeUserDetail(空体 code:0 data:true)。

## 判据速查
| 现象 | 含义 |
|------|------|
| 匿名 system 端点 code:10 login.token.invalid | 网关登录态门控 |
| config/operlog code:1004 | 细粒度权限点存在 |
| userBalance/* header token 时 code:10「非法token」 | 该分支独立 token 校验器 |
| auth/sso/metrics 匿名 code:0 | 唯一免登录数据/指标面 |

## 方法学提示
- token 会话 TTL 短且单会话：同批账号被多会话并发登录会互踢，出现 code:11 login.token.expired 时先现场重登再判定，勿误记为端点门控。
- daliang@devadcs01.top 口令状态可能被其它会话改动（实测中途转 code:27/28），优先用 ops/test/dev/finance。