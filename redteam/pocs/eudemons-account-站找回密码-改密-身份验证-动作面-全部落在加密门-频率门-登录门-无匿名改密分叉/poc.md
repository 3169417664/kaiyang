## 结论
account.eudemons.com 的找回密码链在「改密校验顺序」与「验证码/手机参数」两个判据点上均无匿名可利用分叉，方向可封。

## 关键请求
```
POST https://account.eudemons.com/v3/Handler/Default.ashx
Referer: https://account.eudemons.com/v3/GetPasswordDirectlyV2.htm
Action=directlychangepasswordV2&Business=passwordsafe&username=<u>&verificationType=0
&password=<ct>&confirmPassword=<ct2>&EncryptionVersion=1742801402
→ 200 73B {"Code":10102,"Message":"Attempts too frequent, please try again later."}
```
```
Action=VerificationMobile&Business=IdentityAuthentication&validater=zzzz&mobileVerifyCode=000000&operation=9&username=admin&EncryptionVersion=1742801402
→ 200 83B {"Code":20401,"Message":"You need to login to the Customer Service Center, first."}
```
```
Action=VerificationEmailCode&Business=IdentityAuthentication&validater=zzzz&emailVerifyCode=000000&operation=9&username=<存在或不存在>
→ 两者均 200 88B {"Code":20401,"Message":"The Validation Code entered is incorrect, please enter again."}
```
```
Action=MobileBindCheckCodeSend&Business=PasswordMobile&validater=zzzz&areaCode=86&mobile=<ct>&verificationType=2
→ 200 167B {"Code":20102,"Message":"You need to login to the Customer Service Center, first."}
```

## 签发端
GET /vcode.gif.ashx?pid=<任意业务名>&TextCount=4 → 200 image/x-png 130x53 PNG + 新 ASP.NET_SessionId；不存在的 pid 同样出图（签发端无白名单）。跨业务复用需 OCR 后提交才能判定，未取到。