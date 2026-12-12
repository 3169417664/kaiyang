## 用途
筛掉「通道可用但账户无钱」的空壳/测试商户——这是拿到泄露私钥后最容易被误导的假阳性来源。

## 关键认知（踩坑）
- scene.query=VALID + uni.transfer 自转=PAYER_PAYEE_CANNOT_SAME + 假PID=PAYEE_NOT_EXIST，只能证明「签名/场景/产品权限有效」，**不代表商户账上有钱**。
- 空壳测试商户（开通后自测即弃用）会给出与真实活跃商户完全相同的上述回显，纯靠 uni.transfer 无法区分。
- alipay.fund.account.query 只查托管子户（未开通返回 TRUSTEESHIP_ACCOUNT_NOT_EXIST），**读不到主账户余额**，不能用于判活。

## 只读判活手法：拉对账单
复用证书模式签名（详见 KB#643，charset 必须放 URL query）：

```python
# bill_type=trade(交易) / signcustomer(账务)；bill_date=YYYY-MM-DD
r = call("alipay.data.dataservice.bill.downloadurl.query",
 {"bill_type":"trade","bill_date":"2026-07-15"})
# code=10000 → r["bill_download_url"]（http://dwbillcenter.target131.example.com/...csv.zip）
# sub_code=isp.bill_not_exist → 该日无账单（无交易）
# 有 URL 则直接 GET 下载 zip，内含「..._业务明细.csv」GBK 编码
```
解析明细 CSV（GBK）：数据行以支付宝交易号（纯数字）开头，列含商户订单号/业务类型/商品名称/对方账户/订单金额/商家实收/备注。
汇总行：#交易合计：N笔，商家实收共X元。

## 判据
- 近 1-3 个月抽查多日，若绝大多数日期「0笔、实收0.00元」，仅有零星 0.10 元「测试商品/测试支付」自测单（对方恒为同一账号）→ **空壳测试商户，资金池=0，放弃 uni.transfer 实际下发**。
- 若对账单有持续真实业务交易流水（多笔、多对方账户、金额非 0.1 测试值）→ 商户活跃、账上有真实资金，uni.transfer 下发才有意义。

## 操作注意
- 只读、零成本、无外流；bill.downloadurl 每日 1 次请求，低频 sleep 0.35-0.4s 防限流。
- 日期往前扫找到有流水的日期即停（先探 1,3,7,14,21,30 天前，再在命中区间逐日拉明细）。
- 这是「扩池前置筛子」：对每个候选泄露商户先拉对账单判活，再决定是否投入 uni.transfer/payee 收割，大幅提升 ROI。