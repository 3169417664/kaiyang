# df-client /balance/setPayPassword：支付密码仅凭会员会话 + 单个 6 位 pwd 字段即可自设

## 适用面 / 前置条件
- 目标：**df 线**会员网关（Spring Cloud Gateway + `df-client` 微服务，路径前缀 `/df-client/*`）。本次实测生产宿主 `gw.aolantu.cn`，商户码 `AA88`，TLS 证书过期（必须 `-k`）。
- **同族对照，先去重**：rns 线 `/rns-client/balance/setPayPassword`（kb#1203）是同一缺陷的另一个产品线实例。识别同族的特征：`/member/memberInfo` + `/balance/setPayPassword` 端点名一致、AES 信封一致（key=IV=`64xiq4pD8WQPKlG0`）、头族都是 `M/Ct/x-sys`；差异在商户码（AA88 vs S2MF）、`Ct`（2 vs 6）、宿主与路径前缀。**同一产品线内不要重复建条目，跨线实例才单独记。**
- **一个有效会员 JWT**：`Authorization` 放 JWT **原值，不加 Bearer**。此类站点的会员注册链通常可自动化（短信/图形码门可绕过），因此「有会话」不是强门槛。
- 信封：`body = base64(AES-128-CBC-PKCS7(JSON, key, IV))`，**key = IV = `64xiq4pD8WQPKlG0`**（16 字节 ASCII，从前端 bundle 提取）。请求还带 token 信封 + HMAC-SHA1 sign，直接复用现成客户端（如 `dfcall.py`），不要手搓。
- 固定头：`M: AA88`（商户码，按站替换）/ `Ct: 2` / `x-sys: 1` / `Content-Type: application/json`。
- 信道：`curl --noproxy '*' -k` 直连（走平台代理 = 假阴性）；串行 pacing，单 `(host×path×body)` 只发一次、间隔 ≥6s，避免触发风控。

## 步骤（三步差分，唯一变量 = body 业务字段）

### 0) 基线：账号当前是否已设支付密码
```http
POST /df-client/member/memberInfo HTTP/2
Host: <gw>
Authorization: <会员 JWT 原值，不加 Bearer>
M: AA88
Ct: 2
x-sys: 1
Content-Type: application/json

<base64(AES({"})  , key=IV=64xiq4pD8WQPKlG0)>
```
期望：`200 / 896B`，解密
```json
{"body":{"id":"<uid>","username":"<account>","merchantCode":"AA88","payPwd":false,"safetyPwd":false,"mobile":null,"status":0,...},"msg":"成功","code":200}
```

### 1) 设密（决定性命中）
```http
POST /df-client/balance/setPayPassword HTTP/2
Host: <gw>
Authorization: <会员 JWT 原值>
M: AA88
Ct: 2
x-sys: 1
Content-Type: application/json

<base64(AES({"pwd":"739284"}))>
```
期望：`200 / 88B`，解密
```json
{"body":null,"msg":"成功","code":200,"success":true}
```
说明：body 里**只有** `pwd` 一个业务字段（6 位数字，自造值）。没有验证码、没有旧密码、没有实名、没有 mobile 绑定校验。

### 2) 复核：确认落库
重放步骤 0。期望 `body.payPwd` 由 `false` 翻 `true`，`safetyPwd` 仍 `false`。

## 判据（三条同时成立才判成立）
1. 基线 `memberInfo.payPwd = false`（证明确实未设，排除「本来就是 true」的假阳性）。
2. 单字段 `{"pwd":"<6位数字>"}` 一次请求返回 `code:200 / success:true`，中间无任何二次校验挑战。
3. 回查 `memberInfo.payPwd` 翻 `true` ⇒ 服务端真实持久化，不是伪成功回显。

补充（可选，增强最小变量隔离）：先发一次空业务字段的 `AES({})`，若返回类似 `valid.pwd.empty` 的 400，则证明 handler 唯一必填就是 `pwd`；再发单字段版本。上述两条结果要分别记录，别只发单字段就下结论。

## 定级边界（诚实口径，别虚高）
- **observed**：支付密码（提现/资金流转的唯一资金级二次校验因子）在该生产网关只需「有效会员会话 + 单个 6 位数字」即可自设，无短信验证码 / 无实名 / 无旧密码 / 无 mobile 绑定。该因子不构成独立身份绑定：任何持有会员 JWT 者（会话劫持、令牌泄露、自助量产的会员号）都能自设并通过后续提现流程的 payPwd 前置。
- **未自证（故不上调）**：本账号余额 0.0、未绑定任何收款方式（`getWithdrawInfo` 返回空数组）、未创建提现单、未触达第三方收银台。「设完支付密码后可实际出款」仍需过绑定收款方式 + 余额/流水稽核等 gate。报告里必须把「可自设二次因子」与「可实际出款」分开写。
- 跨线共性：rns 线（kb#1203）已记录同形缺陷，本条目是 df 线独立宿主/独立租户的复现 ⇒ 属平台级共性缺陷，不是同一实例的重复上报，但同一线内禁止再建重复条目。

## 常见失败原因
| 现象 | 原因 / 处理 |
|---|---|
| `code:5004`「登录状态已失效」 | token 过期，或 `Authorization` 加了 `Bearer`；本族用**原值** |
| 200 但 `payPwd` 不翻 true | 伪成功/写失败；必须做写前读+写后读差分，不要只看回执文案 |
| 裸 404 / 双层包裹 404 | 路径前缀错（df 线是 `/df-client/*`，rns 线是 `/rns-client/*`），或信封包裹方式错 |
| 结构性 400 | body 没按 AES-CBC-PKCS7 加密对，或 key/IV 不是 `64xiq4pD8WQPKlG0` |
| 明文 JSON 直接发 | 被加密门挡住；必须 AES 信封 |
| `000` / TLS EOF / 响应被改写 | 走了平台代理，加 `--noproxy '*'`；该宿主证书过期还需 `-k` |
| 字段名不匹配（如 `payPwd`/`password`） | 本族字段名是 `pwd`；先用空体探错误码再定位 |

## 复用要点
- 这类「设置支付密码 / 提现密码」接口的正确性判据永远是**写前读、写后读**，不是回执文案。
- 只要设置动作缺短信/实名/旧密码中的任意一项，提现链上的「支付密码」就只是会话的附属物，不能当独立第二因子。
- 换站复用只改三处：`GW` 域名、`M` 商户码、必要时 `Ct` 值；其余信封参数与端点名同族通用。