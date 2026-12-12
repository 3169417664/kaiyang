# 从前端 JS 还原博彩/聚合站的出金通道表

## 触发场景
会员站（博彩/投注/虚拟币交易），有 `/api/cashier/deposit`、`/api/cashier/withdrawal` 一类端点，
但没有源码、没有登录态、前端 bundle 里也没有商户密钥。

## 关键观察点
1. **一笔充值 = 一个数字 gatewayID**。前端一定有 `switch(t.gatewayID)` 或大段 `case"NN":`。
   `grep -o 'switch(t.gatewayID)' app.min.js` 之后把前后 2~3KB 打出来，就是完整的通道分流逻辑。
2. **按「服务端返回的响应字段」判类型**（比看名字可靠）：
   | 响应字段 | 通道类型 |
   |---|---|
   | `bank_acc`+`bank_no`+`bank_add`+`code` | 银行卡转账（自有支付页）或码商扫码 |
   | `address`+`usdt` | 虚拟币（USDT/TRC20），另有 `/thirdparty/api/qr?data=` 出码 |
   | `url`+`fields{}` | 第三方/第四方表单 POST 跳转（`$("#frmPGPost").attr("action", e.url)`） |
   | `qrcode` / `img` | 聚合扫码 |
   | `window.open(e.url)` | 外挂收银台，站点不参与资金 |
   | `step=9` + `account_number`/`cvv`/`expiry_date` | 卡商/CVV 录单（高风险通道） |
   | `step=7` + 凭证图存图床 | 线下汇款 + 人工凭证审核 |
3. **出金侧看两个点**：
   - `bankBinding` 绑定接口里的安全密码字段（`code` / `pin`）——这是出金的「账户+凭据」双控制点，
     绑定即写入提现白名单，删除也要 pin；拿到会话但没有 pin 仍然无法出金。
   - `withdraw` 的 gateway 枚举：`BankWire`、`USDT/UTRC/UT20/UB20`（链类型当 bank 字段值）、
     一串 `*AP` 通道码（落到 `bank=AP` 即支付宝代付）、`MTZC`、`OTHERBANK`。这串 `*AP` 的个数就是
     站点接入的支付宝代付通道数量。
4. **流水 type 枚举 = 站点自认的通道清单**：`["存款","微信支付","支付宝","线上支付","汇款",...,"USDT支付","免提直充"]`
   直接给出收款方式全谱，比自己猜准。
5. **前端硬编码外部域名必须做归属核验**：`dig` → HTTP 状态 → 页面主体/备案/邮箱。
   实测常见情况是占位符或被误抄的无关公司站（本次 `error.xinhongcy.com` 实为一家地产集团官网）。
   不核验就写进报告 = 编造通道方。

## 证据级别怎么写
- JS 分支里看到的字段/分支 → **observed（源码级）**；
- 通道方是谁、谁给谁结算 → **inferred**，必须有 dig/证书/页面主体支撑，否则不写；
- 登录态才注入的 min/max/paymentName → 标注「未取得，需登录态」。

## 交付形态
- mermaid 流程图（入金 → 站内钱包 ↔ 场馆 → 出金 → 审核 → 下发）；
- 通道表（收款方式 → 结算方式）；
- dry-run 脚本：字段名**照抄站点原样**（本次站点的入金字段就是拼错的 `getwayID`），
  默认只打印报文，真实发送用一个显式 `--arm` 闸门硬拒绝，金额钳到最小单位，收款账户一律占位。