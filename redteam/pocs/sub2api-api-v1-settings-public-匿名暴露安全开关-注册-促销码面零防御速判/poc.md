# Sub2API /api/v1/settings/public 匿名暴露安全开关 → 注册/促销码面零防御判定

## 前置条件
- 目标为 Sub2API 系（GET /api/v1/settings/public 返回 {"code":0,...} 可指纹）。
- 无需任何凭据，匿名即可。带浏览器 UA 更稳；不要带 X-Forwarded-For（CDN _guard 可能拦）。

## 复现步骤
1. **读公开配置**：
   ```
   GET /api/v1/settings/public HTTP/2
   Host: <target>
   ```
   预期：HTTP 200 + JSON 明文列出全部安全开关。关键判据字段：
   - registration_enabled=true → 注册面开放
   - email_verify_enabled=false → 注册无需邮箱验证（任何可收信/一次性邮箱即可，甚至可能不收码）
   - password_reset_enabled=false → 忘记密码链死（走 CVE-2026-27812 相关条目另行判定）
   - invitation_code_enabled=false → 无邀请码门槛
   - totp_enabled=false / passkey_enabled=false → 登录无 2FA 强制
   - promo_code_enabled=true → 促销码兑换面开放（配合注册拿 key 的主要意图）
   - 邮箱后缀白名单为空 → 无邮箱域名限制

2. **admin 面三态指纹（对照确认是 0.2.19 系）**：
   ```
   GET /api/v1/admin/system/version HTTP/2
   Host: <target>
   ```
   无认证时 401 58B {"code":"UNAUTHORIZED","message":"Authorization required"}；
   错误 admin key → 401 62B {"code":"INVALID_ADMIN_KEY"}；错误 token → 401 50B {"code":"INVALID_TOKEN"}。

## 判据
settings/public 200 且 registration_enabled=true、email_verify_enabled=false、invitation_code_enabled=false、promo_code_enabled=true 同时成立 → 注册+促销码兑换路径完全无防御，可直接走 POST /api/v1/auth/register（或对应注册端点）建号后探索 key 获取。

## 失败常见原因
- 返回 403/非 200：站点开了全站强制认证或 WAF 改写，先看 80 明文口（见 sub2api-plain-http 条目）。
- email_verify_enabled=true：注册需真收验证码，转 send-verify-code 枚举/oracle 路线（见 sub2api-邮箱验证码接口条目）。
- invitation_code_enabled=true：需要有效邀请码，注册链受门槛。
- 响应经 CDN 但状态 200 内容异常：确认 UA 正常、未带 XFF。

## 证据（本环境实测）
GET /api/v1/settings/public → 200 {"code":0,...,"registration_enabled":true,"email_verify_enabled":false,"password_reset_enabled":false,"invitation_code_enabled":false,"totp_enabled":false,"passkey_enabled":false,"promo_code_enabled":true}；admin 端点三态 401 58B/62B/50B 与库内 0.2.19 判据一致。