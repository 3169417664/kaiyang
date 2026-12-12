## 漏洞定性
me-api.itcast.cn 的 /manage 管理接口（直连源站 47.96.22.51）对非法 JWT 原样回显 Spring Security / Nimbus JOSE 解析异常全文，泄露后端鉴权技术栈与 JWT 算法白名单（仅 RSA 非对称 RS256/384/512、PS256/384/512），属信息泄露。因 HS256 等对称算法被明确拒绝，无法算法混淆、无法伪造签名，危害不升级，定级 low。

## 结构化复现
1. GET /manage + Authorization: Bearer test → 200 {"code":500,"message":"java.text.ParseException: Invalid serialized unsecured/JWS/JWE object: Missing part delimiters","result":null}
   → 证明：鉴权异常未脱敏，后端为 Spring Security + Nimbus JOSE。
2. GET /manage + Authorization: Bearer <HS256 三段 JWT> → 200 {"code":500,"message":"com.nimbusds.jose.JOSEException: Unsupported JWS algorithm HS256, must be RS256, RS384, RS512, PS256, PS384 or PS512","result":null}
   → 证明：JWT 算法白名单为 RS256/384/512、PS256/384/512（仅非对称），HS256 对称被拒，无法算法混淆。
3. 无 Authorization → 401 {"code":401,"message":"未登录"}（正常门控，非洞）。
4. 响应头含 Spring Security 默认安全头：Cache-Control no-cache,no-store；Content-Type application/json;charset=UTF-8；X-Content-Type-Options nosniff（实测部分头可见，印证 Spring Security 技术栈）。

## 落点位置
- 入口：https://47.96.22.51/manage（Host: me-api.itcast.cn）
- 相邻已验证漏洞：同 host 短信轰炸 /api/itheima/captcha/sms + form 验证码无频控（见 kb 786/787，auth-bypass 类），与本条 info-leak 互补。