# rns-client /balance/setPayPassword：支付密码仅凭会话 + 单字段自设

## 适用面 / 前置条件
- 目标为 rns-gateway（Spring Cloud Gateway）+ rns-* 微服务族；会员端路径 `/rns-client/*`，响应带 `x-response-encrypted: true`。
- **一个有效会员 JWT**（本任务自建账号即可）；`Authorization` 放 JWT **原值，不加 Bearer**。
- 信封：`body = base64(AES-128-CBC-PKCS7(JSON, key, IV))`，**key = IV = `64xiq4pD8WQPKlG0`**（16 字节 ASCII，取自前端 bundle）。
- 固定头：`M: S2MF`（商户码，按站替换）/ `Ct: 6` / `x-sys: 1` / `Content-Type: application/json`。
- `curl --noproxy '*'`：走平台代理会得到假阴性（本次已验证该现象）。

## 步骤（四步差分，唯一变量 = body 业务字段）
### 0) 基线：账号当前是否已设支付密码
```bash
# 明文 {"clientType":6} → AES-128-CBC-PKCS7(key=IV=64xiq4pD8WQPKlG0) → base64
curl -sk --noproxy '*' -X POST "https://<gw>/rns-client/member/memberInfo" \
  -H "Authorization: $TK" -H 'M: S2MF' -H 'Ct: 6' -H 'x-sys: 1' \
  -H 'Content-Type: application/json' --data-binary @body_memberinfo.b64
# 期望 200 / 920B；解密：{"body":{"id":"...","username":"...","payPwd":false,"safetyPwd":false,"mobile":"","status":0},"msg":"成功","code":200}
```

### 1) 探 handler：确认唯一必填是 `pwd`
```bash
# 明文 {"clientType":6}（业务字段全空）
POST /rns-client/balance/setPayPassword
# 期望 200 / 108B；解密：{"body":null,"msg":"valid.pwd.empty","code":400,"success":false}
# 判据：handler 真实存在，且唯一的前置校验就是 pwd 非空——没有验证码/旧密码/实名的字段阶梯
```

### 2) 设密（决定性命中）
```bash
# 明文 {"pwd":"739284","clientType":6}（6 位随机数字，勿用真实口令）
POST /rns-client/balance/setPayPassword
# 期望 200 / 88B；解密：{"body":null,"msg":"成功","code":200,"success":true}
```

### 3) 复核：确认落库
```bash
POST /rns-client/member/memberInfo   # 同步骤 0
# 期望 200 / 920B；body.payPwd 由 false 翻 true，safetyPwd 仍 false
```

## 判据（三条同时成立）
1. 空业务字段 → `valid.pwd.empty`（400）⇒ 只校验 `pwd` 存在，无其它前置。
2. 单字段 `{"pwd":"<6位>"}` → `code:200 / "成功"`，一次请求完成。
3. 回查 `memberInfo` 的 `payPwd` 由 `false` 翻 `true` ⇒ 服务端真实持久化，不是伪成功回显。

## 定级边界（诚实口径）
- **observed**：支付密码（提现/资金流转的二次校验因子）在该网关只需「有效会员会话 + 单个 6 位数字」即可自设，无短信验证码、无实名、无旧密码、无 mobile 绑定要求。即该因子不构成独立身份绑定——任何持有会员 JWT 者（会话劫持 / 令牌泄露 / 自注册账号）都能自设并通过后续提现流程的 payPwd 前置。
- **未自证（故不上调）**：本账号余额与利息均为 0，未提交任何提现单、未生成订单、未触达第三方收银台。「设完支付密码后可实际出款」仍需 P4 绑卡 / P5 稽核流水（`withdrawCheckInfo.needVbaSum`）与真实余额。
- 对照价值：同族 `gw.gwpg.cc` 上同一路径零凭据恒 `5004`（鉴权墙），持会员 token 才进入业务层并成功 ⇒ 能力边界由「是否有会员会话」单一决定。

## 常见失败原因
| 现象 | 原因 / 处理 |
|---|---|
| 200 / 108B `code:5004`「您的登录状态已失效」 | 会话失效或 `Authorization` 加了 Bearer；本族用原值 |
| `valid.pwd.empty` 但已传 pwd | 字段名不是 `pwd`（试 `payPwd`/`password`），或 body 没按 AES-CBC-PKCS7 加密对 |
| 400 结构性错误 / 双层包裹 404 / 裸 404 | 信封或路径前缀错；先跑 rns-gateway 三态判据（裸 404 / 88B 双重包裹 404 / 108B 5004） |
| 明文 JSON 直接发 | 会被加密门挡住；必须 AES 信封 |
| 200 但 `payPwd` 不翻 true | 可能是「首次设置」语义被别的账号先占用，或写入失败；用写前读/写后读差分判伪成功 |
| TLS EOF / 000 | 走了平台代理，加 `--noproxy '*'` |

## 复用要点
- 这类「设置支付密码 / 提现密码」接口的正确性判据不是看回执文案，而是**写前读、写后读**（`memberInfo.payPwd` false→true）。
- 只要设置动作没有短信/实名/旧密码中的一个，提现链上的「支付密码」就只是会话的附属物，不能当独立第二因子；报告时应把「可自设」与「可实际出款」分开写，避免虚高。