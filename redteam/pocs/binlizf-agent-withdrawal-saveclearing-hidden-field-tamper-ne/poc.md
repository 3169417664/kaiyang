# /agent_Withdrawal_saveClearing.html 隐藏字段篡改全阴性（负面情报）

## 前置条件
- 商户面板有效会话（PHPSESSID，商户弱凭据登录）
- 每次提交前 GET /agent_Withdrawal_clearing.html 重新取页面 __hash__（ThinkPHP 表单令牌，一次性）

## 提交体基线
POST /agent_Withdrawal_saveClearing.html
body: userid=1&balance=999999.0000&tktype=1&feilv=3&u[money]=5000&u[brokerage]=150&u[amount]=4850&u[bank]=3&u[password]=123456&auth_type=0&__hash__=<页面取>

## 五组单变量对照结果（全部篡改被服务端忽略）
1. 基线 u[money]=1 → {"status":0,"msg":"单笔最低提款额度：100.00"}（存在下限）
2. balance=999999 + u[money]=5000 → status:1 落单：结算金额=u[money]、手续费恒 3.00、到账=u[money]，余额 -u[money]-3（真实余额扣减，balance 不参与）
3. balance=999999 + u[money]=30000（> 真实余额 29123.39）→ {"status":0,"msg":"余额不足！"}（余额校验读库，不读表单）
4. feilv=0 + u[amount]=999 → 手续费仍 3.00、到账=u[money]（两字段均被服务端重算）
5. userid=2 + u[money]=4000 → status:1，提现单归属商户仍为会话商户（10001），扣款仍扣会话商户余额（userid 不改归属不扣他人余额）

## 判据
- 余额校验取库内真实余额：超额 u[money] 返回 {"status":0,"msg":"余额不足！"}
- 余额链全程吻合：38232.39 → 1120.39，每笔恰好 -u[money]-3.00
- 归属恒等于会话商户号，表单 userid 无效

## 结论
「前端隐藏字段信任 → 无库直接改钱」路线在该入口被证伪。唯一被信任的金额字段是 u[money]，且受真实余额与 ≥100 单笔下限双重约束。若要改金额/余额，须先拿到数据库写通道（db.php/.env/后台 SQL/phpMyAdmin/直连 3306），不存在表单层捷径。

## 失败常见原因
- __hash__ 未重新获取（一次性令牌，重复用会失败）
- 余额不足（真实余额 < u[money]+3）
- u[money] < 100 触发单笔下限
- 会话过期（PHPSESSID 失效）