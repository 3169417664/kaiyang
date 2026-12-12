# sanf ht.php Finance bklog 打款队列凭 token 全程推进（G4 资金下发链路）

## 原理
bkcf 拨款落下的 `cnf_cashlog_bklog` 待处理队列（status=1）暴露了完整人工推进链：收款代理前台 `Finance/bklog_update` 带 cover 凭证提交（1→2）→ admin `Finance/bklog_check` 单参数置已通过（2→3）→ cashlog 表 `fpay_money` 由 0 翻转为金额，即打款入账。整链仅凭两侧 token，无归属/金额/凭证真实性校验。`pay_status` 恒 3「已超时」，代付通道态独立于本队列（不影响本链推进判定）。

## 前置条件
- admin token：ht.php `c=Login` admin/135246 登录（弱凭据 + ddddocr 过码，另见 admin 弱凭据条目）
- 收款代理前台 token：uid1627（密码已重置 md5(123456)）
- 一张待处理 bklog 单（item_id），来源为 Finance/cashlog_bkcf 拨款

## 复现步骤
1. 代理侧提交凭证（bklog status 1→2）：
   POST /ht.php?c=Finance&a=bklog_update
   body: token=<agent>&item_id=<N>&remark=paydone&cover=uploads/2026/11/14/x.png
   判据：{"code":"1","msg":"提交成功","data":{"status":2,"status_flag":"已提交"}}

2. admin 单参数置通过（status 2→3）：
   POST /ht.php?c=Finance&a=bklog_check
   body: token=<admin>&item_id=<N>&status=3
   判据：{"code":"1","msg":"提交成功","data":{"check_time":"...","status":3,"status_flag":"已通过"}}

3. 打款入账字段翻转核对：
   POST /ht.php?c=Finance&a=cashlog_list
   body: token=<admin>&page=1&limit=5
   判据：对应 cashlog 行 id 的 "fpay_money" 由 "0.00" → 实际打款金额（如 "95.00"），"dpay_money" 保持申请额。

## 失败常见原因
- token 过期：ht.php token 失效会返回非 code=1，重登即可
- item_id 不存在或 status 不在期望态：先 bklog_list 查当前队列态
- cover 未传/路径无效：bklog_update 可能拒绝提交，凭证路径用站点相对路径
- pay_status=3「已超时」是常态，不是本链失败，看 fpay_money 字段翻转才算入账

## 证据
- i_agentpay/bup_cover.json：{"code":"1","msg":"提交成功","data":{"status":2,"status_flag":"已提交"}}
- i_agentpay/adm_bcheck3.json：{"code":"1","msg":"提交成功","data":{"check_time":"11-14 06:10","status":3,"status_flag":"已通过"}}
- i_agentpay/cashlog_final2.json：cashlog id=2 "fpay_money":"95.00","dpay_money":"97.00","pay_status":"3"