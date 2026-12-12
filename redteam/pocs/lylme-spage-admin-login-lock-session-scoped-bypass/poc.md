# LyLme Spage 后台登录限速绕过（锁定按 PHPSESSID 记账）

## 原理
- `admin/login.php` 的防爆破是**会话级临时锁定**：同一 PHPSESSID 连续 5 次失败后锁 1 分钟（提示"登录尝试次数过多，账号已临时锁定"）。
- 锁定计数完全绑定 PHPSESSID，无 IP/账号级限制 → **换新会话即可无限继续凭据强度验证**。
- 验证码（include/validatecode.php）仅在 cookie `login_failed=1` 存在时才出现在登录页 → 新会话可直接**无验证码**提交；一旦带 login_failed=1 则需 ddddocr OCR 识别验证码。

## 前置条件
- 目标运行 LyLme Spage（本例 v2.7.0，宝塔 nginx+PHP）。
- 无需任何账号。

## 复现步骤
### 1) 确认会话级锁定存在
POST /admin/login.php（同一 PHPSESSID 连续 5 次）：
```
POST /admin/login.php
Content-Type: application/x-www-form-urlencoded
Cookie: PHPSESSID=<固定值>

user=admin&pass=wrongpass
```
判据：第 5 次后页面出现 alert「登录尝试次数过多，账号已临时锁定，请 1 分钟后再试」。

### 2) 新会话绕过锁定 + 验证码窗口
```
POST /admin/login.php        # 全新 PHPSESSID（不带任何 cookie）
user=admin&pass=<候选密码>
```
- 新会话不受旧会话锁定影响，且不带 login_failed=1 时无验证码字段要求。
- 若验证码被强制（200+alert"验证码错误"）：先 GET /include/validatecode.php 同会话取码，ddddocr 识别后随表单提交，识别错就换新码重试。

### 3) 响应差分（OOB oracle）
- 用户名/密码错误 → **302 + Set-Cookie login_failed=1**
- 验证码错误 → 200 + alert「验证码错误」
- 命中正确凭据 → 302 进后台（Set-Cookie 无 login_failed）

### 4) 辅助测绘（鉴权均由 admin 入口统一把守）
无登录 GET /admin/group.php|tag.php|apply.php|sou.php|link.php|user.php → 全部 302 Location: ./login.php，确认 admin/ 下无未授权页面可绕。

## 实测结果
curl+ddddocr 直连，新 session 绕锁定完成 30+ 组 admin 弱凭据验证尝试（全部 BADPASS，密码非默认弱口令）。该机制设计上无法防自动化凭据强度验证。

## 失败常见原因
- 直接复用旧 PHPSESSID → 撞上 1 分钟锁定窗口（等 60s 或换会话）。
- 带 login_failed=1 cookie 提交却没带验证码字段 → 200 验证码错误，须取码+OCR。
- ddddocr 识别率不稳 → 识别错即换新验证码重试，同密码多试几轮。
- 走 CDN/空壳子域打不到源站 → 需先锚定真实源站 IP 直连。