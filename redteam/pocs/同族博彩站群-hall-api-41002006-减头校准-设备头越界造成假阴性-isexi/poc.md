# /hall/api 41002006「参数异常」的两个报文层成因（siteCode 2958 单变量实测）

## 结论（逐头二分，11 发定死）
在两个完全相同的请求（同路径 /hall/api/member/shortMsg/create、同 chipher body、同 k1/IV、同 guest token）之间，**唯一变量是请求头**，结果如下：

| 额外加的头 | 结果 |
| --- | --- |
| 无（基线 slim 头集） | 200 / 172B `code:1`「发送成功」 |
| `x-device: qa124868` | 200 / 172B `code:1` |
| `browserfingerid: <任意>` | 200 / 172B `code:1` |
| `Accept: application/json, text/plain, */*` | 200 / 172B `code:1` |
| `browserType: Chrome` + `appSystem: web` | 200 / 172B `code:1` |
| `deviceModel` + `physicalDeviceModel` + `operatingSystem` | 200 / 172B `code:1` |
| **`device: PC`（单个头）** | **200 / 74B `code:2006` `errorCode:41002006`「参数异常」** |
| 整字段不发 `token` 头 | **200 / 74B `code:2006` `41002006`「参数异常」** |

⇒ 两个独立的「伪 DTO 门」成因：
1. **`device` 头取值为 `PC`** —— 报文层直接拒，请求不进 handler；
2. **缺少 `token` 头** —— 哪怕只是站点公开下发的静态 guest token，也必须在位。

两者的错误码、包长（74B）、msg（参数异常）与真正的 DTO/身份门**完全一致**，肉眼不可区分。

## 可用的最小头集（2958 实测通，短发包）
```
siteCode: 2958
domain: <主域，如 35f6a2g3rwessa5d6we3sz3.iiwux.com>
platformType: 5
devicetype: 3
currency: CNY
language: zh-CN
x-data-mode: chipher           # 或 json_cipher
Content-Type: text/plain       # json_cipher 用 application/json
x-version: 7.6.14
token: <getSysInfo 下发的静态 guest token>   # 必须，缺则 2006
x-object-id: {"uid":"","browserLanguage":"zh-CN","init":{"device":"<tag>","created":<ts>,"version":"7.6.14"}}
timestamp: <ts>
x-request-id: <uuid4>
x-custom-referer: https://<主域>/
webauthnDomain: <主域>
newJwt: (空)
```
不要带 `device` 头；不要带未在白名单内的 device 系枚举值。

## 判据
- 74B / `code:2006` / `msg=参数异常` ⇒ **先查两件事**：① 有没有带 `device` 头；② `token` 头在不在。都排除了再判 DTO 门。
- 94B / `msg=<field> is a required field` ⇒ 真进字段级校验（如 `phone_number is a required field`）。
- 128B / `code:1120` `无效的手机号` ⇒ 号码格式校验层（证明服务端真校验号码）。
- 172B + `x-env-go-biz-member-center-v2` / `message-center-v2` / `risk-server` 三头 ⇒ 真到业务微服务。

## 为什么重要
同族站上「2006 参数异常」被大量用作阴性结论依据。不加区分就会把「头带错」误读成「接口被墙」，系统性漏掉真实可达的 handler，并把假阴性写进负面前情报误导后续 worker。

## 已知边界（未测部分，别当已证）
- 只测了 `device: PC`。`device` 取其它值（3 / Android / iOS / web / app）是否也触发，**未测**——结论表述应为「`device: PC` 这个值不被接受」，而不是「device 头存在即触发」。
- 只在 siteCode=2958 的一个 api_domain 上验过，未在 1565/1382 等其它租户站复核。
- 未定位是哪一层（边缘代理 / 网关 / Go 中间件）在做这个头校验。