# 背景
mm555.co 族用户线（如 9299967204-xy8）登录后 Set-Cookie: token=<URL编码base64>，解码后为变长二进制密文（样本 388/393B）：固定 4 字节头 1b060200 + 随机体 + 尾部 16B 认证标签（GCM/MAC 型）。无 userid/role/expiry 明文段。管理线（如 30107071-xy8）cookie 名同为 token，但独立密钥环/独立会话。

# 复现步骤
## 1) 登录取 token
GET /Free/VCode 取图形验证码 → ddddocr OCR；本地 RFC6238 按 TOTP 种子推 mfacode；
POST /Member/AjaxLogin?_=...  data=account=<用户>&password=<口令>&code=<OCR>&mfacode=<TOTP>
判据：200 {"State":1,"Msg":"登录成功!"}；Set-Cookie: token=...; httponly; expires≈+7d；另 tokenSID= 被清空。

## 2) 令牌有效性 oracle（阳性对照）
GET /Home/Index  Cookie: token=<原值>  → 200 / 26108B（证明这枚 token 是有效会话凭据）。

## 3) 篡改测试（用户线）
对 /Home/Index 投递：中段翻 1 字节 / 去末 16B / 去末 32B / 截半 / 改头字节 / 追加 1 字节 / 空。
判据：7/7 全部 302 Location: /?ReturnUrl=/Home/Index → 令牌有 MAC/认证标签，密文不可变形，无伪造面。

## 4) 跨 vhost 复用测试（管理线）
基线：无 cookie GET https://<管理线>/System/Index → 302 /Member/Login?ReturnUrl=/System/Index。
带有效用户线 token 原值 → 同样 302，与基线逐字节一致。
再换挂 cookie 名 Token / .AspNetCore.Cookies / AspNetCore.Cookies / tokenSID → 4/4 仍 302。
GET <管理线>/Member/Login 带 token → 200/7747B「管理员登录」页，响应无 Set-Cookie（管理线对 member token 无任何识别痕迹）。

# 判定
- 用户线令牌 = 密文+完整性校验型不透明令牌，无结构可伪造面（padding oracle 一类除外，本面未测出）。
- 会员令牌跨线复用不成立：管理线独立密钥环/独立会话，admin 面必须自身登录（且账号绑 IP 白名单，另见 kb mm555-admin-login-protocol-and-account-ip-whitelist）。
- 令牌伪造直穿管理线白名单的路线收口。

# 常见失败原因
- 出口被源站 geo 封（US 出口 403/11566B geo 页；须 TW 类出口）。
- OCR 错 → State:5 验证码错；TOTP 时间漂移 → mfacode 失效。
- 代理污染回显造成假 200/假 302：python requests 必须 trust_env=False 或 curl --noproxy '*'。
- 管理线对高频有限速（X-RateLimit-Limit:150/60s），逐发串行。

# 证伪条件
若后续拿到管理线自身 token 且发现与用户线同密文可解密、或某线路接受会员令牌返回 200，则本"跨线/不可伪造"结论对该时点不成立。