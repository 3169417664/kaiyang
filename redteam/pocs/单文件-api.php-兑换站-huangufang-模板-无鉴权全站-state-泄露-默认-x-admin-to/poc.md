## 判据
- `GET /api.php?action=state` 不带任何头返回 MB 级 JSON 且含 cards[].code → 泄露成立
- `POST /api.php?action=redeem {"code":"000000"}` → 422，正确码 → 200 且回商品清单 → 匿名可兑现
- app.js 出现 `option<REDACTED>['X-Admin-Token'] = ... || '<默认值>'` 且该默认值对 admin_settings 返回 200 → 后台失陷

## 利用链（实测）
create_batch 造卡 → 匿名 redeem → 匿名 create_order → admin ship_order → 匿名 order 详情复核。
卡在 create_order 时被置 used、balance 归零；订单进 pending 队列，达到 dispatchThreshold 后后台显示可安排配送。

## 坑
- 无文件上传/无路径参数 → 无法落 PHP webshell，register_session 不适用；持久入口只能是 admin token/账号
- jdAppKey 为空时 ship_order 返回 jdSubscribe.skipped，物流轨迹/到货不可由接口确认
- H5 微信未配置 openid 时客户发货通知 failed（wechatAdminNoticeStatus 仍为 sent）