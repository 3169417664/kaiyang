SPA 证据：InterestIndex.AfQFFaor.js（transferIn/transferOut）、DirectTransferIndex.CGF4qpIu.js（transfer 表单对象）。

真实契约（AES-128-CBC 信封，IV=5421698523412578，key=md5(session_key+uid)[:16]，头 siteCode/currency/token/x-object-id/x-version:9/x-data-mode:chipher）：
- POST /hall/api/yuebao/saveGold  body {"accessGold": <number>}       // 不是 amount/amt/money/gold
- POST /hall/api/yuebao/takeoutGold body {"accessGold": <number>, "passwd": "<6位提现密码>"}
  · 错密码回 200 {"code":423,"errorCode":4108423,"msg":"提现密码错误,请重新输入"}
  · accessGold<0.01 回 "转出金额不能低于0.01"
- POST /hall/api/yuebao/getInterest body {}                            // 领取利息
- POST /hall/api/yuebao/loan/user/loan body {"amount": <number>} （其余 loan 叶见 /api/yuebao/loan/*）
- POST /api/agent/promote/transfer body {"toUseridx":<uid>,"toUsername":"<账号>","amount":<number>,"password":"<6位>","remarkInternal":"","remarkUser":""}
  · 缺 toUsername 回 41060"参数异常"；键齐全后进入业务门
- POST /api/member/user/giftRecvV2 body {"receiveId":"<id>"}           // 缺键=41030"receiveId为必填字段"，随后有设备类型门

开关门（同族白标需先看这些，否则会误判为“金额被拒绝”）：
- /api/yuebao/index 的 switchStatus=0 ⇒ saveGold/takeoutGold/getInterest 正金额一律 41080"余额宝还未开放"；0/负值仍是"转入金额必须大于0"（缺键同文案，极易误判）
- promote/transfer ⇒ 41060"代理转账功能已关闭"；loan ⇒ 6509000002"借款服务已关闭，请联系客服"
- giftRecvV2 设备类型门：devicetype 头 1/3/6 均回 41030"当前设备类型错误"（服务端取设备类型来源未明）
- SPA 内无 redeem/exchange/convert/redpacket 类资金写叶