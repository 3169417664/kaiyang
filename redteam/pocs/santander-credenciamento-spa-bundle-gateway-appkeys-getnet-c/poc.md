# Santander credenciamento SPA：生产网关密钥与 Getnet 收单 API 契约明文泄露

## 复现
```
# 0) SPA 完全匿名
GET /credenciamento/ HTTP/1.1
Host: credenciamento.<bank>.com
→ HTTP/2 200 (3769B) <title>Credenciamento</title>
  引用 chunk-2M6J2ZGN.js / chunk-GWJF4DKX.js 等 10 个 chunk

# 1) 配置 chunk：两把生产网关密钥
GET /credenciamento/chunk-GWJF4DKX.js
→ 200
var e={production:!0,url_assets:"assets",
       zupAppKey:"<REDACTED>",
       apigeeAppKey:"<REDACTED>"};export{e as a};

# 2) 业务 chunk：key 使用端点 + Getnet 契约
GET /credenciamento/chunk-2M6J2ZGN.js
→ 200
urlChangeKeysZup:`https://esbapi.<bank>.com/cryptographic-security/v2/key/public/js?gw-app-key=${e.zupAppKey}`,
urlCreateSession:"https://cross.api.<bank>.com/exp_accreditation_portal_getnet/v1/sessions",
... 共 21 条（sessions / orders / offerings / products / calculator / files 等）
```

## 判据
1. 根页与全部 chunk 无鉴权可读；
2. 配置 chunk 出现 `production:!0` 与两个 key 常量；
3. 业务 chunk 出现 key 拼接进 URL 的用法与完整 API 契约。

## 影响
- 两把生产网关应用密钥（esbapi / cross.api Apigee）明文暴露，属新泄漏凭据（与既有 T8/AVI/legacy key 不同）；
- 同时暴露 Getnet 收单门户 21 条业务 API 路径，构成后续越权/业务逻辑测试入口。

## 未证实项（如实标注）
本轮未做「真 key vs 随机 key」的两态差分，故不声称已能未授权取数；
按信息泄露 medium 登记。拿到 key 后先做差分再决定是否升级。

## 失败排查
| 现象 | 原因 |
|---|---|
| chunk 404 | 构建变更，需从根页重新提取文件名 |
| 根页 403 | UA 被边缘策略拦 |
| grep 不到 key | 变量被压缩，改 grep 字符串常量与 URL |
| 走代理假 200 | 缺 `--noproxy '*'` |