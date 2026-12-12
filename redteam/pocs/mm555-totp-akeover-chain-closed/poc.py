# mm555 账号接管 MFA 链闭合打法（读secret→本地推码→单发绑定）

## 链路（全实测 2026-11-15 06:21Z）
1. 持会话 GET /Member/MFASetting → 页面 JS 明文渲染 otpauth://totp/MFA-mp555?secret=<Base32>（服务端持续下发，跨 session 有效）。
2. 本地 RFC6238（SHA1/6位/30s）推导当前码：`hmac.new(b32decode(secret), pack('>Q', t//30), sha1)` → 末字节低4位偏移取 4 字节 &0x7FFFFFFF %10^6。
3. POST /Member/SaveMFASetting，body 仅 `mfacode=<推导码>`，无密码/短信/旧码 → `{"State":1,"Msg":"保存成功!"}`。
4. 绑定后页面不再下发 secret（mfa_table→info_table），攻击者持有的 secret 成为账号唯一 MFA 种子。

## 登录口判据
- /Member/AjaxLogin mfacode 空串 → State=1, ValidType:0：MFA 未在登录口强制；但绑定后可主动带 mfacode=推导码 登录，防会话竞争。
- 凭据登记：credential_id=47（secret+推导方法）。

## 脚本
/opt/artex/data/tasks/23/i2947/totp_chain.py（出口探测→单次登录→读secret→推导→单发验证，全 requests + ddddocr，无浏览器）。
证据：chain_result.json / save_mfa_resp.txt / mfasetting_{verify,after}.html / totp_derived.json。