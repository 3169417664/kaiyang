# Momopay 生产支付网关未鉴权商户存在性枚举（/npay/AjaxOpen/preCheck）

## 原理
生产 api.momopay.net 的商户支付网关 `/npay/*` 在签名校验【之前】先做商户存在性检查，并把检查结果以不同的错误文案/状态码返回：
- 商户不存在 → 404 `{"code":404,"message":"Merchant not found"}`
- 商户存在但未配置 signKey → 403 `{"code":403,"message":"Merchant sign key not configured"}`

`sign` 可为任意死值即可触发分叉 —— 构成一个未鉴权、不受 dealer/merchant 登录频控约束（约 2.5s/请求连发 40+ 次无 429/验证码）的商户编号（sys_no）枚举面。

## 前置条件
- 无需任何凭据或签名（sign 传任意死值如 <REDACTED>）。
- 必须用 `Content-Type: application/x-www-form-urlencoded`；JSON 体不被解析，报 "Missing parameters"。

## 复现步骤
1) 负对照基线（随机编号）：
```
POST /npay/AjaxOpen/preCheck HTTP/1.1
Host: api.momopay.net
Content-Type: application/x-www-form-urlencoded

sys_no=MZZZZZ9&sign=<REDACTED>
```
→ 404 `{"code":404,"message":"Merchant not found"}`

2) 存在性 oracle（真实商户）：
```
sys_no=M10001&sign=<REDACTED>
```
→ 403 `{"code":403,"message":"Merchant sign key not configured"}`

3) 批量枚举：sys_no 依次 M00001~M00008、M10001~M10020，间隔 ≥2.2s；判据 403=存在，404=不存在。实测仅 M10001、M10002 命中 403，其余全 404，无频控响应。

## 网关其余真实路径（侦察补充）
- `/npay/UtInRecordApi/orderGateWay`：建单，缺 order_id/order_amount 时 400 报错回显。
- `/npay/AjaxOpen/queryOrder`：查单，identifier + sys_no + signKey MD5 验签。

## 边界（为什么只到枚举、打不进建单）
生产确实实现验签，且命中的商户均未配置签名密钥（403 sign key not configured），网关建单/查单对命中商户全被 403 拦住，pay_url → cashier token 链无法从网关侧推进。本条目的价值是**商户名单枚举**，不是建单。

## 失败常见原因
- 用 JSON body → "Missing parameters"（必须 form-urlencoded）。
- 期望枚举后直接建单/查单 → 命中商户未配置 signKey，全部 403。
- dev 种子商户编号（如 M85340）在生产不存在，不能当正对照。