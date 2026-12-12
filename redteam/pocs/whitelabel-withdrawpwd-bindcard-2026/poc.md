# 提款密码免旧密首次设置 + 绑卡口令口径差异

## 适用
y35016.com / y35015.com / y35012.com（y3666.com 跳转壳解出的白标站点），Java/Spring + Vue SPA，前端硬编码 RSA-1024 公钥。

## 请求模板
```
POST /api/user/updateWithdrawPwd
Authorization: Bearer <token>
version: 5.6.12.0
client-type: web
device-id: <ACCESS_UUID>
finger-id: GEE3-01-...
Xign: base64(RSA1024(str(unix秒)))
Content-Type: application/x-www-form-urlencoded

withdrawPwd=<b64(RSA_pkcs1v15("987654"))>
```

## 实测结果（zzqx723547，2026-11-03）
- hasWithdrawPwd=false → 该请求 → `{"code":0,"message":"操作成功"}`，info 翻转为 true（免旧密、免 safeCode、免短信/TOTP）
- 二次设置 → `{"code":400,"message":"设置提现密码失败，已设置过提现密码。"}`（非任意改密）
- `/api/agent/member/updateWithdrawPwd` 的 `memberAccount` 被忽略，对不存在账号也回"已设置过"→ 无横向改密面
- `/api/user/v2/bindCard` 用刚设置的提款密码作 cashPassword → `账号密码错误!!`（服务端 getValidPwd 失败）；去掉字段 → `20006 + RSA 挑战`（动态码）；→ 绑卡校验的是**登录口令**
- `/api/withdraw/v2/save` cashPassword 填 '987654'/'111111'/'x' 一律 `会员取款虚拟账户不存在`；空值 `提现密码不能为空` → 只判非空
- 提现限额接口（会员级）：singleCashMoneyUpperLimit=10000000，Lower=100，usdtSwitch=1，bankSwitch/weChat/aliPay=0，virtualNoLimit=TRC,HuiWang,ERC,USDT

## 坑
- 别把"设置成功"当"可出款"：真实前置是登录口令 + 已绑定虚拟收款账户 + 余额。
- 账号注册后 virtualCurrencyCount=0，前端提示"最多支持添加 0 个虚拟币账户"，说明平台对新会员限制绑卡。
- 绑卡 geeToken 传任意非空串即过验证码层（另见任务#12 finding#1013），之后才落到口令校验。