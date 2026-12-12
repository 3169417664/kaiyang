路径均取自 shop /v3/api-docs（34 条）。8 枪实测（每 URL ≤2）：

1) POST /payment/drixpay/create  body {}  无任何认证头
   → curl 25s 无字节超时（HTTP 000, len=0）
2) POST /payment/drixpay/create  body {}  apiKey=testapikey123, sign=0123456789abcdef0123456789abcdef, timestamp=1794396568530
   → 200 {"code":-2,"msg":"非法用户,ApiKey不存在","data":null}
3) POST /payment/drixpay/refund  body {}  无任何认证头
   → 25s 无字节超时（HTTP 000）
4) POST /payment/drixpay/refund  body {}  Authorization: <自持 api-c RS256 JWT 裸 token>
   → 200 {"code":-2,"msg":"无权限进行退款操作","data":null}
5) GET /payment/drixpay/query  无参无认证 → 200 {"code":401,"msg":"token不能为空","data":null}
6) GET /payment/drixpay/query  无参 + 裸 token → 200 {"code":-2,"msg":"tradeNo 或 orderId 至少传一个","data":null}
7) GET /payment/drixpay/refund/query  无参无认证 → 200 {"code":401,"msg":"token不能为空","data":null}
8) GET /payment/drixpay/refund/query  无参 + 裸 token → 200 {"code":-2,"msg":"refundNo、tradeNo、orderId 至少传一个","data":null}

判读：
- 商户签名层并非"全局缺失"：create 端点确实解析并校验 apiKey（不存在即拒）。
- 文档明确 Authorization 用户 Token 为替代认证方式（"选择此方式需要登录，不需要签名"），token 进入业务层符合设计，不算绕过。
- 退款写接口对普通用户 token 返回"无权限进行退款操作"，即使拿到任意用户 JWT 也不能直接发起退款。
- 遗留：sign 值是否真校验，需合法 apiKey 才能验证（本轮无合法 apiKey，未做凭据强度验证）。
- 异常指纹：完全无认证头的 POST 稳定挂起 25s 零字节（两次），带假 apiKey 或 token 均秒回。