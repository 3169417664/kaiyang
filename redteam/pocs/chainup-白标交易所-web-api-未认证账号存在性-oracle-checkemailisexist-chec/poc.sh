# ChainUP 白标 web-api 账号存在性 oracle

指纹：前端 chunk 含 `X-Build-Version: <40hex 构建哈希>`、`exchange-client`、`exchange-language`；接口前缀 `/spot/api/common/*`、`/futures/api/*`、`/benefit/v2/*`、`/customer/api/*`；公开配置接口 `POST /spot/api/common/public_info_v7` 返回数百 KB 站点配置（其中 url 字段会泄露 otc/motc/futures 等未公开子域、测试 S3 桶名、供应商域）。

未认证可读（按设计公开，用于铺面）：public_info_v7、futures public_info_v2、home、siteConfig、areaCode、gainers-list、close-symbol-price、benefit new-user/task-list、rebate/conf、app_download、getBotId、is_us_ip。
未认证不可读（app JSON code=10002 Not logged-in）：user_info、account_balance、address_list、record/new_deposit_list、profit-loss、futures record/account、benefit user/balance、rebate/reward-record-page。

签名面：前端 transformRequest 无 sign/md5/HMAC/nonce；X-Build-Version 不校验（篡改/删除同样成功）→ 无防重放，认证只靠 exchange-token。

账号枚举：
- POST /customer/api/user/checkEmailIsExist {"email":...} → data.hasReg
- POST /customer/api/user/checkMobileIsExist {"mobile":...,"countryCode":"86"} → data.hasReg
无鉴权、无验证码、无速率限制（8 连续请求全 200）。

其他观察（同套系统可复用）：
- GET /spot/api/get_login_qrcode_id 匿名下发 qrcodeId（login_qrcode_1_<ms><5alnum>），status 接口对任意 qrcodeId 都返回 code=0 且含 token 字段（空），会话对象未与发起端绑定。
- POST /spot/api/common/is_us_ip 信任 X-Forwarded-For：回显 ip 取自该头。
- 边缘判别：应用鉴权为 HTTP 200 + application/json code；阿里云 405 拦截页为 HTML（含 g.alicdn.com/frontend-lib/antidom.js），gateway 404 为 nginx HTML。不能用状态码判鉴权。