## 可重放脚本（工作目录 data/tasks/61/i14651）
step1_mailtm.py（建箱取 token）→ step2_setemail.py（绑定）→ poll_mail.py（收信取令牌）→ step3_verify.py / step4_validate.py（validate + bootstrap 复核）→ step5_gate.py（提现接口门槛复测）。

## 关键观测
- mail.tm 域名池 GET https://api.mail.tm/domains 只有 fldubai.com，target 接受。
- set-email 只能改一次（前端 confirm 文案 "This cannot be changed later."），改后原 wallet 本地邮箱被替换。
- 令牌格式 Z0FBQUFBQnE3MUlr... → base64 解为 gAAAAAB...（Fernet 签名 blob，约 332 字符），提示若 SECRET_KEY 泄露可伪造任意邮箱验证令牌。
- 验证后 KYC 仍 kycMode=legacy / kycLevel=0 / fiatRequiresKyc=false，无需 sumsub 即可继续出款。