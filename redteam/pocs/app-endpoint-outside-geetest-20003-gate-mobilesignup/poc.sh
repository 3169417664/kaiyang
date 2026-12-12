# App 侧新增注册端点 /api/auth/mobile/mobileSignup 未纳入 GeeTest 20003 反自动化闸门

## 前提
- 目标为 Spring 网关 + H5 站点，认证端点前缀 `/api/auth/*`，全站唯一的反自动化前置校验是 GeeTest（业务码 **20003**，`data` 为极验 challenge 串）
- 零凭据、零 Cookie、零 token
- 请求体必须是 `application/x-www-form-urlencoded`（**JSON body 不被识别**，会一直报「密码不能为空」）
- 同窗对照需要的头族：`version: 3.1.5`、`client-type: h5`、`tenant: <租户码>`

## 三步判定：同窗对照 → 字段 oracle → handler 存在性

### 1) 同窗对照（命门：同一分钟、同一 body，只换路径）
```bash
H=https://<target>
HDR=(-H 'Content-Type: application/x-www-form-urlencoded' \
     -H 'version: 3.1.5' -H 'client-type: h5' -H 'tenant: <tenant>')
B='username=artxprobe9&password=Pass1234!&currency=USDT&language=zh-CN'

curl -sk -X POST "$H/api/auth/v3/signUp" "${HDR[@]}" --data "$B" -w '\n[%{http_code} %{size_download}]\n'
# → HTTP 200 / 397B
#   {"code":20003,"data":"c3Kz...","succeed":false}          ← 极验门（对照组被拦）

curl -sk -X POST "$H/api/auth/mobile/mobileSignup" "${HDR[@]}" --data "$B" -w '\n[%{http_code} %{size_download}]\n'
# → HTTP 200 / 128B
#   {"code":10012,"traceId":"...","message":"币种不能为空[...]","data":null,"succeed":false}
#   ⇒ 未回 20003，直接进入业务 DTO 校验
```

### 2) 逐字段 oracle（证明每层都被真实解析，非通配兜底）
| 提交字段 | 回显 |
|---|---|
| `username=ab` | `用户名必须为4-50位字母或数字组成[NNN]` |
| `username=<ok>&password=` | `密码不能为空[NNN]` |
| `+password=abcd1234` | `币种不能为空[NNN]` |
| `+currency=USDT` | `语言不能为空[NNN]` |
| `+language=zh-CN` | HTTP 400 `{"code":500,"message":"服务器繁忙，请稍后再试！[NNN]"}` |

每条文案带不同的 8 位流水号（`[26073129]` 这类），可用于确认「确实是服务端逐层走到哪一步」。

### 3) handler 存在性（排除「路径不存在所以不触发极验」的替代解释）
```bash
curl -sk "$H/api/auth/mobile/mobileSignup" -w '\n[%{http_code} %{size_download}]\n'
# → HTTP 200  {"code":405,"traceId":"...","message":"不支持当前请求方式[NNN]"}
curl -sk -X OPTIONS "$H/api/auth/mobile/mobileSignup" -w '\n[%{http_code}]\n'
# → HTTP 403  "Invalid CORS request"
```

## 判据
- **成立**：同一时刻同一 body，v3 认证端点回 20003、mobileSignup 回 10012 业务码；逐字段错误文案不重样；GET 同路径回 405
- **不成立**：mobileSignup 也回 20003；或补齐字段后返回 code:0（那性质升级为可直接注册，不再是「口径不一致」）
- **不要只测一个端点**：`/api/auth/v3/signUp`、`/signIn`、`/thirdSignIn` 都要各打一发做对照，才能证明「闸门整体在、只有这个端点漏」

## 500 上限（已穷尽，别重复走）
补齐全部必填后固定 HTTP 400 + `code:500`，以下四类方向都不消除：
- 16 种 `currency × language` 组合（USDT/usdt × zh-CN/zh_CN/zh/en/vi/vi-VN/VN/CN）
- 口令 6/8/10/16/17 位明文，以及两种 RSA 公钥加密密文（172B / 344B）
- 追加 `siteCode/tenant/tenantId/phone/dialCode/areaCode/smsCode/email/geeToken/captchaKey/popularizeId/registerMode/rePassWord`（单个或全量）
- App 头族（android / 7.1.x）+ `EGHybridApp` UA + `?client-type=android`
- 附：用户名 `admin` / 随机名 三态响应长度与码完全一致（128B / 500），**不构成用户名枚举**

## 路径来源（为什么 H5 侧测不到）
App 内置 H5 包 `site.zip` 的前端 bundle 原文：
```js
L(St,"phoneRegister","/api/auth/mobile/mobileSignup")
```
线上 H5 的 321 条路径表中**不存在**该路径 ⇒ 属 App 端新增面。这条是「App 包 = 新攻击面清单」的实证：把 APK/内置 H5 包里的 `api/` 路径全量 grep 出来，与线上 H5 路径表做差集，差集就是增量面。

## 影响与定级
绕过了全站唯一的反自动化前置校验，并暴露业务层参数解析与错误明细（含多语言文案 + 流水号）；但当前服务端内部异常导致无法完成注册、拿不到 token ⇒ **low**。若运营开关恢复（`/api/config/system` 里 `smsSwitch`、`isEnableRecharge` 这类），该端点即为无验证码注册入口，届时可升 medium/high。

## 常见失败原因
- 用 JSON body → 一直报「密码不能为空」，误判成字段缺失
- 没做同窗对照 → 无法区分「该端点无闸门」与「闸门整体已关闭」
- 只测一个字段就下结论 → 若服务端是通配兜底（任何 body 回同一条），会误判；必须逐字段 oracle 看文案是否递进
- 把 405 / 404 当结论 → **405 恰是 handler 存在的证据**；404 空 body 才是路径不存在
- 换 App 头族想「解掉 500」→ 本族实测无效，500 是服务端内部异常，不是头/字段问题