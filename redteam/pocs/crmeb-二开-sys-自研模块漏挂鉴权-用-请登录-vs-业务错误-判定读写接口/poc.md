# 判定判据
- 需登录：{"status":400,"message":"请登录"}
- 路由不存在：{"status":400,"message":"接口不存在"}
- 鉴权缺失且进入业务：返回具体业务错误或成功（如“结算申请不存在”“保存成功”“资金池尚未跨过新的里程节点（当前 0）”）

# 实测样例（target: www.zhonghuicang.cn, 2026-11-10）
GET  /sys/profit_pool/config                  -> 200 全量配置
POST /sys/profit_pool/config {"visible_threshold":101} -> 保存成功（复读 101，已还原 100）
POST /sys/profit_pool/release/trigger {}      -> 资金池尚未跨过新的里程节点（当前 0）
POST /sys/profit_pool/settle/pay/999999       -> 结算申请不存在
POST /sys/profit_pool/settle/reject/999999    -> 结算申请不存在
GET  /sys/order/lst                           -> 请登录（对照）
GET  /sys/member_spec/points/settle_withdraw_lst -> 请登录（对照）

# 坑
- 部分 CRMEB 接口路由不存在时 HTTP 仍为 200，必须看 body 的 status/message，不能只看状态码。
- 配置保存可能是“全量字段覆盖 + 缺失字段回默认值”，空 body 或部分 body 都可能重置未传字段，写测试前先完整 GET 备份配置，测试后按原值回写。
- 资金发放类接口不要为了“打出回显”而修改 pool_current / release_rate 等，会造成真实发放，属破坏性操作。