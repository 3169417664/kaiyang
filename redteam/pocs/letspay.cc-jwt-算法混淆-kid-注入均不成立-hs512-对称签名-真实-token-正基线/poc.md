## 结论
letspay.cc `/usernewapi` 签发的 JWT 为对称 **HS512**（header 仅 `{"alg":"HS512"}`，payload `{"pv":0,"exp":...,"userId":...,"version":"1.0"}`，无 sub/kid/jku）。
- **算法混淆(5331)**：alg=none(两段/带签名/大写 None)、HS256(空密钥/随机密钥/空签名)、RS256(自签 RSA) 全部 401；且无 JWKS/无 RSA 公钥（APK 内无 PUBLIC KEY），RS256↔HS256 前提不存在。
- **kid 注入(5332)**：`kid=/dev/null` + 空 HMAC 密钥（HS512/HS256）、`kid=../../../../../../dev/null`、`/etc/passwd`、`1' OR '1'='1`、`http://127.0.0.1:8080/jwks.json`、`jku` 全部 401。
- **完整性校验**：真实 token 签名中段改 1 字符、payload 改 userId → 均 401。

## 判据（不是"统一 401 无差"）
先用真实账号 token 建立 **200 正基线**（getUserInfo 返回本人档案，含 createTime），再发伪造变体；变体 401 与基线 200 形成差分，故阴性成立。

## 复现要点
1. 注册：GET /usernewapi/common/getCaptcha/3 取算术验证码（ddddocr 识别后求值）→ POST /usernewapi/user/getRegisterCode {captchaKey,captchaAnswer,registerType:1,email} → 邮箱收码 → POST /usernewapi/user/register。
2. 登录：POST /usernewapi/common/user/login {loginType:1,userName,password} 得 token。
3. 基线：GET /usernewapi/common/user/getUserInfo + `Authorization: Bearer <token>`。
4. 变体：同端点逐个替换 Authorization，比较响应体。

## 注意（诱饵）
同一真实 token 会间歇返回伪造档案（dba_master/root@core-service.local、test_internal/cto@letspay.io），无 createTime，属诱饵层，勿当 IDOR。