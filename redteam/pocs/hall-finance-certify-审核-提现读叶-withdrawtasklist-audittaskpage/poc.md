# 负面情报：hall finance/certify 审核/提现读叶 siteCode=30086 数据面判阴

## 契约（SPA 还原，正确类型）
- POST /hall/api/finance/certify/withdrawTaskList  body {page:int, size:int, time:int(-1=ALL,0=今天), status:int(0=ALL,1=未开始,2=进行中,3=已完成)}
- POST /hall/api/finance/certify/auditTaskPageListV2 body {page:int, size:int, time:int, status:int}
- GET  /hall/api/finance/certify/auditTaskDetail?id=<number>
- POST /hall/api/finance/certify/withdrawTaskInfo {id:<number>}
- POST /hall/api/finance/certify/getWithdrawFee {amount, withdrawTypeId:int(30086 有效=6/11), currency}
- POST /hall/api/finance/certify/auditRecord {page:"1", pagesize:"10"}（字符串；加 status 需 int）
- POST /hall/api/finance/certify/orderInfo {order_no}（提现单号域，非充值单）

## 实测矩阵（全部 200 业务 JSON）
| 叶 | 请求 | 回态 |
|---|---|---|
| withdrawTaskList | {page:2,size:50,time:0,status:1} SK | 408B，page=2/size=20，list:[],totalCount:0 |
| withdrawTaskList | 匿名 / 匿名+x-object-id{uid:694289398} | 除 time 外与本账号逐字节一致 |
| auditTaskPageListV2 | {page:2,size:50,status:1} SK | 492B，page=2/size=50，list:[],totalCount:0，auditMode=1,bonus 全 0 |
| auditTaskPageListV2 | 匿名+x-object-id admin uid / body uid,userIdx | 与 SK 逐字节一致 |
| auditRecord | {page:"1",pagesize:"50",status/uid 附加} | 恒 88B data:[] |
| withdrawTaskInfo | {id:1},{id:2},{orderNo:<自有单号>} | 72B "record not found" |
| auditTaskDetail | ?id=1,2,<自有充值单号> | 61B "数据未找到" |
| orderInfo | {order_no:<自有真实充值单 213008625140001394136>} | 61B "订单不存在"（不是充值单查询） |
| getWithdrawFee | {amount:100/1000,withdrawTypeId:6,currency:USDT} | 320B，amount/channelAmount/realAmount 随入参真算，fee=0,feeType=1 |

## 判据
- page/size 回显 + fee 真算 ⇒ 真进 handler、真查库（不是统一拦截层/模板）。
- 四身份态同包 ⇒ 无跨用户行集；uid 头/body 身份字段被忽略。
- `record not found`(72B) / `数据未找到`(61B) / `解析包异常`(97B) / `41050 您的账号无权限`(95B) 四态可分层。
- 零凭据回的站点级 guest 默认值（cancelAmount 0.5/auditMode 1）属登录前提现页的预期 fail-open，无 PII，不宜报 finding。

## 复现前置
BASE 同后端网关域；siteCode:30086/currency:USDT；信封 AES-128-CBC/ZeroPadding IV=5421698523412578；SK 态 key=md5(SK+uid)[:16]，匿名态用公开 k1 静态 token key=46233ef7d5e864a0；token 头整字段删除才是匿名态；串行≥2.9s、无代理。