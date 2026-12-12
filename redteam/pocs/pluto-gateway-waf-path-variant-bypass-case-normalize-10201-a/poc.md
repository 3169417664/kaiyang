# WAF 路径变体绕过（网关前，按小写关键字拦截型）— 已验证打法 + 利用性边界

## 原理
WAF 对约 76 条 `/v1` 路径按**小写关键字**（idcard/bankcard/slideshow/experiment/submitLoan 等）做 403 拦截，但对路径段不做归一化（不折叠大小写、不去重斜杠、不去尾缀），导致变体路径绕过规则直达后端网关。

## 前置条件（签名协议，复现必带）
- 请求形式：POST form，字段 `timestamp` / `appId=17` / `data` / `sign`
- `data` = AES-ECB(当前毫秒时间戳, key=<从 APP bundle 提取>) → URL-safe base64
- `sign` = md5(data + <salt 常量，从 APP bundle 提取>)
- UA: okhttp/4.9.3
- 需直连（`curl --noproxy '*'`）；走记录代理会 TLS 断连

## 复现步骤（2026-11-11 直连实测）
1. 基线（WAF 拦截）：`POST /v1/idcard/info`（同签名协议）→ 403 HTML 拦截页
2. 大小写变体：`POST /v1/IdCard/Info` → 200 `{"code":10201,"message":"miss Authentication param"}` ⇒ WAF 已绕过、到达网关
3. 多余斜杠：`POST /v1//idcard/info`、`/v1/idcard//info` → 同上 200/10201
4. 尾缀：`/v1/idcard/info/`、`/v1/idcard/info;`、`/v1/idcard/info?a=1` → 同上
5. tourist 匿名接口：`POST /v1/tourist/index/uniteProduct` → 200 `{"code":200,"message":"请求成功","data":[]}`（免登录但 data 空）

## 对照组（仍被拦，别浪费请求）
`/v1/IDCARD/INFO`（全大写也被拦）、`/v1/idcard/info%20`、`/v1/idcard%2finfo`、`/v1/./idcard/info` 均 403。

## 利用性边界（本条核心价值）
- 绕过 WAF 只是"通到网关"，**网关层鉴权（10201 miss Authentication param）在所有绕过变体上仍然强制**。
- 鉴权头枚举：Authorization/token/TOKEN/sessionId/deviceId 等 40+ 候选 header 名均无法改变 10201 响应；且 WAF 对 header 值"类随机串"特征直接 403（16+ 位十六进制/UUID/base64 值必触发）。
- 鉴权参数不在 HTTP 头、不在加密 body 的 token/userId 字段，确认在 NativeNet native 层组装 → 需脱壳/hook 提取，与 APK 逆向方向配合。
- tourist 匿名接口可通但 data 为空数组，3 个 channel 值均空，无数据泄露；未发现免登录返回业务数据的接口或 IDOR。

## 失败常见原因
- 没带签名协议/UA → 网关直接拒绝
- 走了代理出口 → TLS 断连（必须 --noproxy 直连）
- 用全大写路径或 URL 编码斜杠 → WAF 仍拦（这些变体本环境无效）
- header 里塞随机串值（UUID/base64/hex≥16 位）→ 触发 WAF 类随机串规则 403

## 证伪条件
若提取出 native 层鉴权头后，某"绕过变体 + 鉴权头"组合返回 200 业务数据，则"无独立可利用性"结论作废，需升级重评。

## 修复建议
WAF 对路径先归一化（大小写折叠、去重斜杠、去尾分号/尾点/尾斜杠）再匹配规则。