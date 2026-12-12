# jpvsgc 系博彩网关：createTryAccount 匿名批量建号 + 建号即登录

## 0. 适用面（先指纹）
- Spring Boot API，路径前缀 `/api`，统一响应 `{"head":{"errCode":"0000","errMsg":"操作成功","encrypted":true},"body":"<base64密文>"}`。前端为 91a2c0 族 Vue SPA（pc.html + app.js）。
- 边缘是 WAF（本环境 EdgePlus 类），对源 IP 敏感：`GW_805021`（IP 黑名单 → 前端跳 `/403?ipBlack=true&srcIp=...`）、`GW_899998`（WAF 拦截，带 country/srcIp/goCode/region）。**JP/US 出口基本被挡，用 HK 类/商用 SOCKS5 换 sid**。
- 站点常量（换站需重抠）：`productId=PcTfdNK4EdJvxLpbvoV8Kn2798OrtxE2`、`AppId=E2110control channelDC886499B9C8E18A4DCECADD4`、`v=1.0.0`、`domainName=www.<host>`、body AES key=iv=`pJK8xVrtLrBHhW4r`、前端 hardcoded webkey 公钥 `MIGfMA0GCSq...wIDAQAB`（登录口令 RSA 用）。

## 1. 前置条件
1. 能过基线的出口：`GET https://www.<host>/api/` 回 **HTTP 404、79 字节、`{"path":"/"}`**（穿 WAF 到达 Spring Boot）。免费池存活率极低（122 条约 7 条过），**一 IP 一两次就换**。
2. 匿名 webToken（无需账号）。

## 2. 签名 / 加密算法（复刻自前端 app.js）
```python
sortString = lambda s: ''.join(sorted(s))[::-1]     # 字符降序
qid = secrets.token_hex(16)                          # 32 hex，每次现算
t   = str(int(time.time()*1000))
Sign = md5(sortString(body_json) + qid + AppId + v + (token + u2token) + t)
# sign2 = HMAC-SHA256(key = u2token；匿名首包用 "WEB-V2-ANON")
msg  = "\n".join(["WEB-V2", METHOD, path, query, AppId, v, qid, t, token,
                  sha256(body_json).hex()])          # path 不含 /api 前缀
sign2 = hmac_sha256(key, msg)
```
请求头：`Sign, AppId, Qid, v, t, domainName, needEncrypt:1, token, deviceId, sign2` + `Origin/Referer https://www.<host>/pc.html`、`Content-Type: application/json;charset=utf-8`。
响应解密：`<REDACTED>(key=iv=pJK8xVrtLrBHhW4r)` → 去 PKCS7 → JSON。

## 3. 四步请求（建号 → 登录 → 读画像）
```
# 1) 匿名票据（sign2 用 WEB-V2-ANON）
POST /api/webToken  body={"productId":"PcTfdNK4EdJvxLpbvoV8Kn2798OrtxE2"}
→ 0000；DEC={"info":"<b64 → {deviceId,u2token,token}>"}   # info 还要再 b64 解一次

# 2) 匿名建试玩号（★核心：captcha 给 null）
POST /api/customer/createTryAccount
body={"captcha":null,"captchaId":null,"productId":"PcTfdNK4EdJvxLpbvoV8Kn2798OrtxE2"}
头带 1) 的 token + deviceId + 新 qid/t/sign2
→ 0000，DEC={"rfCode":"1025359177","loginName":"a02gt1024231","password":"000555",
             "customerType":0,"starLevelName":"VIP 0","currency":"CNY",
             "authenBind":"0","mobileNoBind":"0","emailBind":"0",...}
   注意：响应里直接给明文 loginName + 明文默认口令，无需邮箱/手机/实名。

# 3) 用该凭据即时登录，得真实会员会话
POST /api/customer/login
body={"loginName":"a02gt1024231",
      "password":"<RSA-PKCS1v15(前端 webkey) of 000555>",
      "randomStr":<毫秒时间戳>, "productId":"...","captchaId":null,"captcha":""}
→ 0000 + 会员 JSON（会话即会员态）

# 4) 会员会话读本人画像（证会话有效）
POST /api/customer/getByLoginName  body={"productId":"...","loginName":"a02gt1024231"}
→ 0000，DEC 含 registDate/lastLoginDate 等完整会员字段
```
批量：换出口/换 token 重复 2)，每次拿全新号；`loginName = a02gt + 递增序号`，`password` 为 6 位固定型口令（如 000555/333555/555666/777888）。

## 4. 判据（成立 / 不成立）
- **成立**：createTryAccount `head.errCode=0000` 且解密后出现 `loginName`+`password`，`rfCode` 互不相同；`captcha=null` 与传假码结果一致 ⇒ 服务端漏挂图形验证码前置、未验证手机/滑块。再用 login 回 0000 即证「明文下发的凭据可直接登录」。
- **跨账号越权为阴性**：同会话把 getByLoginName 的 loginName 换成他人号（如 a02gt1062432/1052562/1069826）→ `GW_890206`，读写限制在本人 → 故影响是「匿名无限批量建号 + 自有会话」，不是批量接管他人账号，定 medium。
- **不成立/换出口**：`GW_890201 会员访问凭证为空`（token 未带/失效）、`GW_805021`（IP 黑名单）、`GW_899998`（WAF）、rc=56/97（代理死）。一律换过基线的出口再来，别在同一 IP 死磕。

## 5. 迁移要点
- 换域名只改 `domainName` 头与 BASE；`productId/AppId/AES key/前端 webkey` 从该站 pc.html/前端 bundle 重抠。
- 发任何包前先跑 `GET /api/` 79B 基线，否则大量 97/56 噪声掩盖真实错误码。
- 该签名方案（sorted 反转 + md5 + sign2 HMAC-SHA256）与其它网关的 E 函数不同，别照搬。