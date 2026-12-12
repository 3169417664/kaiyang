# 结论
mm555.co 白标盘（9299967204-xy8 线路）为**信用额度盘**：/Member/Info 原文「会员：mp555(A盘) / 额度类型：信用额度 / 信用额度 78 (余额:0) / 盘口：ABCD盘 / 低频彩额度 0」。
会员端无充值、提现、红利、体验金、转账金额表单；/Pay/* /Wallet/* 控制器不存在。

# 路由判型（GET，全部 404 Content-Length:0）
/Pay/Index、/Member/Recharge、/Member/Deposit、/Member/Transfer、/Member/Bonus、/Wallet/Index、/Free/Index、/Member/Money、/Member/Credit、/Mobile/Member/Recharge、/Mobile/Pay/Index、/Mobile/OutSite/Recycle、/OutSite/Balance、/OutSite/GameList
存在：/Member/Info(200/66444)、/Mobile/Member/Info(200/178040，字段同 PC)、/Member/Online(POST → {"State":1})、/Notices/Msg(公告)、/OutSite/Index(200/1139「出错啦」)、/OutSite/Recycle(POST)、/OutSite/Transfer(POST)。

# 余额 oracle
POST /PlaceBet/QueryResult?lotteryType=NMCHK6 → {"Result":0.0,"UnResult":77.0,"accountLimit":0.0,"AccType":2,"accountLimitList":{"accountLimit_2":0.0,"accountLimit_0":0.0,"accountLimit_4":0.0}}
（Result=已结、UnResult=未结；mp555 未结 77，账户余额 0）

# 金额信任测试（逐发落盘）
- /OutSite/Recycle：FromSite=WEB / +Amount=1000 / +Amount=-500 → 三次均 200/45B {"State":-1,"Msg":"未启动第三方游戏"}；Amount 未被处理，与金额无关。
- /OutSite/Transfer：FromSite=WEB → {"State":-1,"Msg":"请选择转出账户！"}；OutAccount=WEB|AG|1、Account、FromAccount、OutSite、AccountType 各带 Amount=1000（及 Money/TransType 变体）→ 全部 {"State":-1,"Msg":"无效参数!"}；连发触发 {"State":-1,"Msg":"操作过于频繁，请稍后再试！"}（X-RateLimit-Limit:30/Window:60）。未到达金额处理层。
- 改额前后 QueryResult 逐字相同 → 余额不变。

# 运维提醒
mp555 是**单会话**：并发登录会把前一会话踢成 {"State":-2,"Msg":"您的帐号会话已经超时或在其他地方被登陆！"}；多 worker 并行登录时会互相顶号。

# 对「资金死锁」的意义
此盘资金来自上级代理授信额度（信用额度 78），会员端无法自助充值；真实注单验证只能依赖该授信额度或第三方游戏启用，或走管理线调整额度（admin 侧）。