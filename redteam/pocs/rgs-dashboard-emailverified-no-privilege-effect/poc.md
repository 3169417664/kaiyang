# RGS 后台 emailVerified 权限墙：阴性封口 + 验证邮箱可复用手法

## 判据速查
- 只测两件事即可判定：GET /platforms/<code>/admins/<adminId>/permissions 是否仍 `[]`；任一条已实装读路由（/bets、/admin/users、/roles…）是否仍 403 `{"message":"Forbidden"}`。
- 若 permissions 非空或任一路由 200 → 本结论错误（实测无此现象）。

## 可复用手法：给 Firebase 账号做真实邮箱验证（mail.tm）
```bash
# 1) 建可控邮箱（fldubai.com 为 mail.tm 当前可用域）
curl -s https://api.mail.tm/domains
curl -s -X POST https://api.mail.tm/accounts -H 'Content-Type: application/json' \
  -d '{"address":"qaXXXX@fldubai.com","password":"<强口令>"}'
TOK=$(curl -s -X POST https://api.mail.tm/token -H 'Content-Type: application/json' \
  -d '{"address":"qaXXXX@fldubai.com","password":"<强口令>"}' | python3 -c 'import sys,json;print(json.load(sys.stdin)["token"])')
# 2) Firebase 注册 + 发验证信
curl -s -X POST "https://identitytoolkit.googleapis.com/v1/accounts:signUp?key=<WEB_API_KEY>" \
  -H 'Content-Type: application/json' -d '{"email":"qaXXXX@fldubai.com","password":"<强口令>","returnSecureToken":true}'
curl -s -X POST "https://identitytoolkit.googleapis.com/v1/accounts:sendOobCode?key=<WEB_API_KEY>" \
  -H 'Content-Type: application/json' -d '{"requestType":"VERIFY_EMAIL","idToken":"<idToken>"}'
# 3) 轮询收信并提 oobCode（邮件主题 "Verify your email for rgs-dashboard-production"，通常数秒到达）
curl -s https://api.mail.tm/messages -H "Authorization: Bearer $TOK"
curl -s https://api.mail.tm/messages/<id> -H "Authorization: Bearer $TOK"   # 从 html/text 里正则 oobCode=([^&]+)
# 4) 完成验证（返回 idToken claim email_verified=true，且重登持久）
curl -s -X POST "https://identitytoolkit.googleapis.com/v1/accounts:update?key=<WEB_API_KEY>" \
  -H 'Content-Type: application/json' -d '{"oobCode":"<oobCode>"}'
```
判据：`accounts:update` 返回的 idToken 解码后 `email_verified:true`，再 `signInWithPassword` 重登仍 true。

## 实测结果（2026-11-09，task#36）
- admins/login 200：`{"adminId":"01a1c016-b02d-746d-be04-edfe1d47c0fd","emailVerified":true,...}` —— 字段确为令牌 claim 镜像（未验证账号同路由回 false）。
- GET /admins/<id>/permissions → 200 `[]`。
- 13 条已实装读路由（/bets、/jackpotWins、/gamesConfiguration、/admin/users、/admins、/roles、/userCredits、/userCredits/grant、/platformTransactions、/reports/games、/reports/transactions、/paytables/paytableNames、/reports/players）全 403，响应体 23B 逐字节相同；/users、/players、/transactions、/betHistory 404。
- POST /roleAssignments {}、POST /roles {} → 403（权限先于 schema），不因已验证放行。
- 未验证对照账号（email_verified=false）同路由 403 逐字节一致 ⇒ 唯一差异就是 emailVerified 展示字段。

## 边界
- 不要因此放弃 mail.tm 手法本身：它对任何"需要 email_verified=true 的合法自助流程"（改密、生成密钥的 UI 门等）都可前置，只是 RGS 后台没有任何服务端门依赖该 claim。
- 该结论仅覆盖 emailVerified 这一个 claim；角色/权限仍由服务端 roleAssignment 体系决定，零权限身份无法自助分配（见 fact 20097/20129 家族）。