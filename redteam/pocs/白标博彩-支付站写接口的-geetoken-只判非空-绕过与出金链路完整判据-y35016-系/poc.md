## 适用条件
- 白标博彩/支付 SPA（webpack 多 chunk + Geetest4 + 自定义请求头拦截）
- 写接口统一返回 `{"code":500,"message":"服务器繁忙 [xxxxxEX]"}` 表示缺头/缺加密契约

## 判据（按顺序）
1. **头契约**：从前端 bundle 抠出 `version`、`device-id`(localStorage ACCESS_UUID)、`finger-id`、`Xign=base64(RSA-1024-encrypt(unix秒))`；补齐后错误码从 `xxxxEX` 变为业务码即通过。
2. **geeToken 绕过**：同一接口
   - 不传 → `code:20006` + RSA 密文（挑战）
   - 传 `undefined` / `null` / `0` / `{}` / 任意非空 → 直接业务报错 ⇒ 服务端只判非空，极验形同虚设。
3. **出金真实卡点**（不要把钱投在验证码上）：
   - `GET /api/user/info` → balance、bankcardCount、virtualCurrencyCount、userType
   - `GET /api/user/cards` → `data:{}` 即无可用收款账户；前端 config `isUserVirtualBindCount` 决定能否绑
   - `GET /api/withdraw/withdrawLimit` → `bankSwitch/usdtSwitch/aliPaySwitch/weChatSwitch`（0=通道关闭）
   - `POST /api/withdraw/v2/save` 四种 withdrawType(A/B/V/W) 的业务报错各不相同，可用来区分「通道关闭 / 无账户 / 权限不足」
4. **提现密码**：`cashPassword` 常见只判非空（空→"提现密码不能为空"，任意值→继续业务）。注意错误密码会触发「取款密码输入错误次数超限」，不要盲爆。
5. **入金链路**：`GET /api/recharge/online_pay?amount=&payType=&type=3&payChannelId=` 返回上游收银台 URL；`GET /api/recharge/page` 可见 `tpInterfaceCode`（如 NewUsdtPay=好支付无单存款）与金额；上游 `GET /api/v1/public/deposit-request?request_id=` 返回一次性 USDT-TRC20 地址、金额、30s 超时 ⇒ 必须真金付款，无空投/赠送到账接口。
6. **成本核算**：无余额 + 虚拟账户上限 0 ⇒ 即使充值成功也没有合法提现单可下。

## 坑
- 若 `bindCard` 同时校验地址格式与提现密码，服务端错误分类（「数据无法解密」vs「请稍后再试」vs「允许绑定…」）看起来像可用的盲注 oracle，但实测同一密码多次请求结果会漂移，**不可作为密码比对判据**，不要据此爆破。
- 上游收银台 SPA 的 `/admin` 需要登录+TOTP，`/public/deposit-request` 是公开的；上游 API 网关为 AWS (ap-northeast-1)。