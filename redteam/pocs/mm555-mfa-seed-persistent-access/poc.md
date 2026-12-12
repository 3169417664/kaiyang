# MFA 种子持有 → 持续通行证（账号接管强化）

## 判据链
1. 已登录会话 GET /Member/MFASetting → 页面 JS 明文渲染 otpauth://totp/MFA-mp555?secret=<BASE32>（绑定前）。
2. POST /Member/SaveMFASetting 只需 mfacode（无密码/短信/旧码）→ {"State":1,"Msg":"保存成功!"}，绑定落库。
3. 绑定后 MFASetting 不再下发 secret → 攻击者持有的种子成为账号唯一 TOTP 种子。
4. 本地 RFC6238(SHA1,6位,30s) 推导码 → AjaxLogin 带 mfacode → {"State":1,"Msg":"登录成功!","LoginInfo":{"ValidType":1}}（空码为 ValidType:0，带码 ValidType:1 = 登录口真实校验 TOTP）。
5. 会话劫持者由此获得：持续推导二次验证码、阻止受害者自行重绑（需先 RefreshMFA 逐出）。

## 实测（2026-11-15 06:28Z, 任务23）
- AjaxLogin mfacode=026369（本地推导）→ State:1 ValidType:1，出口 cliproxy TW
- Member/Index 200/26106B logged=True；MFASetting secret_leaked=None（绑定生效）
- 驻留 watcher（i2950/watcher.py）登录链升级 mfacode=totp() 后重登录成功 06:33:02 ValidType:1
- 绑定后旧空码登录链 100% 撞 {"State":-1,"Msg":"请输入MFA验证码!","Key":"07"}——该 Key:07 即「账号已绑 MFA」指纹

## 持久入口形态
驻留脚本 watcher.py 内嵌 MFA_SECRET + totp() 每次登录自动推导，实现「凭据+种子」双持有永久账号控制。