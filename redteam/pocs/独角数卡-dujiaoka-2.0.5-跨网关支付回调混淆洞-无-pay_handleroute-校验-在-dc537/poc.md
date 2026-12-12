判定表与矩阵见 /opt/artex/data/tasks/43/i11201/pay_controllers_verdict.md

线上 dc53741e 各控制器 handleroute 期望值：
- Alipay: '/pay/alipay'(RSA, merchant_key 作 ali_public_key)
- Wepay: '/pay/wepay'(merchant_pem, XML md5)
- Mapay: '/pay/mapay'(merchant_pem, 订单号字段名是 pay_id 不是 out_trade_no)
- Paysapi: '/pay/paysapi'(merchant_pem)
- Payjs: '/pay/payjs'(SDK merchant_pem)
- Yipay: '/pay/yipay'(merchant_pem)
- Paypal: '/pay/paypal'(不验签但只写日志，不 completedOrder)
- Vpay: 'pay/vpay'(merchant_id)
- Coinbase: 'pay/coinbase'(HMAC-SHA256 merchant_pem)
- Epusdt: 'pay/epusdt'(merchant_id)
- Stripe: 无 handleroute 校验，但 charge/check 需真实 Stripe key 与真实 Source 对象

复现要点：
1) GET /pay/yipay/alipay/{order_sn} 把 order.pay_id 改绑到 14，并从表单读到 merchant_id=1784。
2) Vpay 签名 = md5(payId + param + type(数字 1/2) + price + reallyPrice + merchant_id)；常见坑：type 传 'alipay' 字符串算出的 sign 必错。
3) Epusdt 签名 = md5(ksort 后 k=v& 串(跳过空值与 signature) + merchant_id)。
4) 只要版本含 pay_handleroute 校验，pay_id=14 打 vpay/epusdt 在验签前就 fail，与密钥无关。