## 判据
- 入口：POST /payment/trc20/verify，JSON：{"order_sn","userAddress","toAddress","usdtContractAddress","txHash"}
- 成功回显：{"success":true,"message":"交易验证成功，订单状态已更新"}
- 金额不匹配回显：{"success":false,"message":"转账金额不匹配，预期: 95.000000, 实际: 1000.800000"}
- 地址/哈希不匹配：{"success":false,"message":"未找到匹配的TRC20转账记录"} / 「无法从Tronscan API获取交易信息」

## 利用步骤
1. POST /create-order（无需 _token、无需 Cookie）gid=<商品>&id=<商品>&by_amount=<数量>&payway=23 → 302 /bill/<SN>
2. 选一条金额==订单实付（精确到 6 位小数）的真实 TRC20 USDT 转账（to 必须是收款地址之一；from 必须是该 tx 的 from，链上可查）
3. POST /payment/trc20/verify 提交该 tx 的 hash/from/to/contract → success
4. GET /detail-order-sn/<SN> 确认「已完成 / 实际支付价格」

## 已证否（别重复走）
- 不发卡：自动发货商品（京东账号新号 ¥2.00）用 2.0 USDT 真实交易验证成功后，卡密 textarea 仍为空 → 该接口不调用 completedOrder/makeCards，「completed 但缺卡」订单也无 cron 补发（观察期内未变）。
- 无 SQLi：order_sn 传 ' OR '1'='1 与 ' AND SLEEP(3)-- - 均「订单不存在」，耗时与基线一致。
- 无 SSRF：txHash 传 http://127.0.0.1:6379/ 无内网回显。
- 无兄弟发卡路由：/payment/trc20/{check,notify,callback,confirm,complete,query,order-check}、/payment/trcontrol/* 全 404。

## 取卡的正确方向
要拿到商品卡密必须另找可调用 OrderProcessService::completedOrder 的入口（后台 /houtai 凭据、文件写→改代码、或带 merchant_pem 的网关回调），仅靠该接口无法取卡。