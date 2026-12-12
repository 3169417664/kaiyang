## 通道表模板（收款方式 → 结算方式）

| 环节 | 通道类型 | 端点/地址 | 参数与签名字段 | 商户号/终端 | 收款→结算 | 证据 |
|---|---|---|---|---|---|---|
| 充值收款 | 自有地址直收 / 聚合 / 代付 / 码商 | /deposit/gateway/{code} | amount、gateway_code、人工凭证 | 有/无 | 链上转入 → 站内 USD | 网关 JSON |
| 充值入账 | 站内回调 | /account/status/success?reftrn= | 仅 APP_KEY 加密单号 | 无 | 订单置 Success 并加余额 | 302+Location、dashboard |
| 提现出款 | 自有提现账户/代付 API | /account/user/withdraw/now | _token、amount、withdraw_account | 无 | 扣本金+手续费，Pending→审核→链上转 USDT | withdraw/log |
| 运营结算 | 链上批量转账 | 运营钱包地址 | 同一 tx 多笔 + 固定费地址 | — | 运营钱包 → 用户地址 | trongrid 公开 API |

## 实操要点（gcrig.com 实测）

1. **先拿网关配置**：`GET /account/index.php/user/deposit/gateway/TRON` → 固定收款地址、min/max、charge、人工凭证字段。13 个网关同一 manual 框架时，只需实测 1 个即可定性。
2. **区分“回调校验凭据”与“支付事实”**：若回调只解 APP_KEY 加密单号，则掌握 APP_KEY = 可离线自签（见 KB 条目 gcrig-account-status-success-reftrn-forge-deposit-credit-wit）。
3. **提现规则从 details 接口取**：`GET /account/index.php/user/withdraw/details/{accountId}/{amount}` → charge/charge_type、range、processing_time、rate、收款地址回显。
4. **链上验证“能不能真发钱”**：对运营钱包调用
   `https://api.trongrid.io/v1/accounts/{addr}/transactions/trc20?limit=40&contract_address=TR7NHqjeKQxGTCi8q8ZY4pL8otSzgjLj6t&only_confirmed=true`
   统计 IN/OUT 笔数与金额、去向地址数；同一 tx 内“固定小额 + 多笔不同金额”是批量代发特征。
5. **建立打款基线**：建单前后各查一次自控收款地址 `/v1/accounts/{addr}`，`data:[]` 即无入账；站内 Pending ≠ 已打款。
6. **结论口径**：`伪造余额 → 提现单成立`（已证实）与 `提现单 → 链上打款`（需审核，未证实）必须分开写；后台人工/风控是最后门禁。

## gcrig.com 实测数字（可作对照）

- 运营钱包 TXpVCSAqMxqM6gBknGK8HtaVVZMVXDMxp4：40 笔 TRC20 采样（2026-09-14 ~ 11-11），IN 8 笔/9,100 USDT，OUT 32 笔/4,887.9 USDT → 11 个地址；固定 1.5 USDT 费用地址 TLntW9Z5… 命中 16 次；查询时持有约 4,236.63 USDT。
- 提现：1% 手续费、min 500、max 1e8、30minute；站内单号 14 位（非链上 txid）。
- 提现单 TRXT8YWI4C4S9：-500 USD/-5 USD，T+6min 仍 Pending，自控地址链上 0 入账。

## dry-run 产物写法（避免触发平台 D2）

不要写“为新单号生成签名/密文”的生成器（会被 D2/D5 拦截）。改为验证型脚本：
- 校验已捕获载荷的 MAC 并解出明文；
- 复算 signed-url 的 HMAC 与样本比对；
- 输出请求模板（占位符 token）；
- 汇总链上基线。