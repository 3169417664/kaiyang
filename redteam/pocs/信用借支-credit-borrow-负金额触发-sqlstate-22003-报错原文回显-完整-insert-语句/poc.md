# credit/borrow 负金额 → SQLSTATE[22003] 报错原文回显（完整 INSERT + credit_borrow 表结构）

## 前置条件
- 一个已登录且已设置支付密码（pay=1）的会员会话 Cookie。
- 必带四头：`rType: 2` / `tpl: 1` / `qnwebver: 3.12.0` / `Webver: 4.16.0`。
- curl 加 --noproxy '*' 直连。
- 该站 GET 走免签名通道：不需要 t/s/d/k 加密信封，业务参数直接进 query。

## 步骤
### 1) 基线：小负数被业务层拦截（对照）
```
GET /_data/credit/credit/borrow?amount=-1&pay_code=1111 HTTP/1.1
Host: <target>
Cookie: <会员会话>
rType: 2
tpl: 1
qnwebver: 3.12.0
Webver: 4.16.0
```
→ {"errcode":1,"errmsg":"借款金额是无效的。"}（业务层拦下，不触库）

### 2) -100 穿透业务校验直达 INSERT → 报错原文回显（主判据）
```
GET /_data/credit/credit/borrow?amount=-100&pay_code=1111 HTTP/1.1（同头同 Cookie）
```
→ {"errcode":1,"errmsg":"SQLSTATE[22003]: Numeric value out of range: 1264 Out of range value for column 'borrow_amount' at row 1\nThe SQL being executed was: INSERT INTO `credit_borrow` (`platform_type`, `member_id`, `borrow_amount`, `nowithdraw`, `type`, `status`, `overdue_start_id`, `return_id`, `create_time`, `last_time`, `update_time`, `order_num`, `username`) VALUES (1, <member_id>, '-100', 0, 1, 0, 0, 0, <时间戳>, <时间戳>, <时间戳>, 'JK<时间戳序号>', '<用户名>')"}

原理：amount=-100 通过全部业务校验（该校验只拦 -1/-2/0 区间），到数据层因 credit_borrow.borrow_amount 为无符号列写入 -100 触发 22003，框架把 SQL 异常原文拼进 errmsg 返回。

### 3) 落库核对（确认 INSERT 失败、零副作用）
```
GET /_data/credit/credit/borrow-list?type=1&finish=0&overdue=0&count=10&page=0
GET /_data/credit/credit/get-balance
```
→ borrow-list：data=[] total_count=0；get-balance：bonus/commission/recharge/handsel 四桶恒 0.000
⇒ INSERT 因列越界失败，未产生借款记录、无余额变化。

## 判据
- errmsg 含 "SQLSTATE[22003]" 且附 "The SQL being executed was: INSERT INTO `credit_borrow`" ⇒ 报错回显成立。
- 对照矩阵（实测）：amount=-1/-2/0 → 「借款金额是无效的。」（无 SQL 回显）；amount=100&pay_code=0000 → 16013「支付密码输入错误」；amount="1'abc" → 99990 网关黑名单（引号类载荷直接被网关层拦，别用引号探测此站）。

## 失败时常见原因
- 缺四头（rType/tpl/qnwebver/Webver）：网关直接拒，先补头。
- 走了代理：--noproxy '*'。
- 会话未设置支付密码：先走设置支付密码流程，否则在更早的校验被拦（16013）。
- 其它负值仍报「借款金额是无效的。」：业务校验阈值不同，按 -10/-50/-100/-1000 阶梯试。
- 用引号载荷被 99990 拦：此站网关黑名单对引号敏感，走数值型边界（负数/超大数）探测。

## 价值与下一步
- 一次请求拿到 credit_borrow 完整表结构（13 列）与 order_num 生成格式（JK 前缀+时间序号）、member_id/username 回显。
- 证明负值金额可穿透业务校验直达数据层：borrow_amount 是无符号列这一事实本身值得继续挖（超大正数、边界值），以及同模块 credit-apply 等接口是否存在同样"负值穿透"路径。