# 宾利支付 sanf 后台：代理 kb_balance 任意充值 + cashlog_bkcf 拨款落账

## 前置条件
- sanf 码商后台（ht.php）有效 admin token（token 随 POST body 提交）
- 二级密码：135246（与 cdata_act 同一套，md5 后提交到 password2 字段）

## 步骤 1：任意代理 kb_balance 充值（User/pay_balance）
POST /ht.php?c=User&a=pay_balance
body: token=<admin_token>&uid=<代理uid>&money=<金额>&ptype=4&remark=<标记>&password2=<md5(135246)>

判据：{"code":"1","msg":"操作成功","data":{"kb_balance":<新值>}}
实测：uid=1627，money=1000 → kb_balance 0→1000。

回读核对：
POST /ht.php?c=User&a=agent_list  body: token=<admin_token>&page=1&limit=100
→ data.list 中对应用户行 kb_balance 字段已更新（1627 → "1000.00"）。

## 步骤 2：提现单拨款落账（Finance/cashlog_bkcf）
POST /ht.php?c=Finance&a=cashlog_bkcf
body: token=<admin_token>&item_id=<cashlog行id>&account=<代理账号>&account_id=<代理uid>&money=<单笔拨款额>

判据：{"code":"1","msg":"操作成功"}；回读 cashlog_list：该行 dpay_money 累加（1.00→2.00 可重复累计），同时代理 kb_balance 同额扣减（1000→998）。

累计封顶校验：money=100 对提现单 real_money=97 时返回
{"code":"-1","msg":"累计拨款额度已超过提现实际到账"}
→ 拨款额度按提现单实际到账金额（real_money，本例 97）封顶，超额部分无法落账。

## 已知局限（常见失败原因）
- cashlog_bkcf 只做"拨款落账/扣代理余额"，不改打款状态：单据 pay_status 仍显示「已超时」，未发现独立推进打款态的端点（推审核态走 cashlog_check，另见对应条目）。
- money 超过 real_money 剩余额度会被「累计拨款额度已超过提现实际到账」拦截；需小金额多次累计。
- 二级密码错误 → 资金操作被拒；密码与 cdata_act 共用一套，可先在低风险接口验证。
- admin token 失效 → 返回登录态错误，需重新走 Login/loginAct（admin/123456 + 4 位验证码 ddddocr）。