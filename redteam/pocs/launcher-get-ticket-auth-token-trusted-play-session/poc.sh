#!/usr/bin/env bash
# 启动器注册/激活 → get-ticket → 主站 /auth/{ticket} 换 trusted PLAY_SESSION
# 依赖: curl (支持 --resolve)、一个可收信邮箱。DNS 为泛解析时必须钉源站 IP。
set -uo pipefail

# ==== 参数 ====
LAUNCHER_IP="<launcher 源站IP>"          # 例：45.142.246.189
MAIN_IP="<主站源站IP>"
LH="cn-launcher-prod-01.<main-domain>"   # 启动器 vhost（同族还有 launcher-prod-01.<main-domain>）
MH="<main-domain>"                       # 主站域名（Play 应用）
EMAIL="reg_$(date +%s)@<你的临时邮箱域>"  # 未注册会被真实建号，必须记账
PASS="<StrongPass123>"                   # ≥8 位，含大小写与数字
CK="$(mktemp)"

# ==== 1) 拿启动器会话 ====
curl -sk --noproxy '*' --resolve "$LH:443:$LAUNCHER_IP" \
     -c "$CK" "https://$LH/" -o /dev/null -w 'step1 %{http_code}\n'
# 期望 Set-Cookie: launcher_session=<26字符>; domain=<main-domain>

# ==== 2) 匿名注册（captcha 传空） ====
curl -sk --noproxy '*' --resolve "$LH:443:$LAUNCHER_IP" \
     -b "$CK" -c "$CK" -D - \
     -X POST "https://$LH/action/account/register" \
     -H 'Content-Type: application/x-www-form-urlencoded' \
     --data-urlencode "email=$EMAIL" \
     --data-urlencode "password=$PASS" \
     --data-urlencode "captcha=" \
     --data-urlencode "os=aa"
# 期望: 200 [true,"Регистрация прошла успешно, подождите..."]
# 注意：部分区域会忽略你传的 password，改为系统生成密码并邮件下发。
#   此时收信取 "Пароль: <系统密码>" 与激活链接（见第 3 步 B）。

# ==== 3A) 未激活也取票（区域 A 适用） ====
TICKET=$(curl -sk --noproxy '*' --resolve "$LH:443:$LAUNCHER_IP" \
         -b "$CK" "https://$LH/action/get-ticket" | tr -d '"')
echo "TICKET=$TICKET  (期望 48 字符)"

# 对照：仍处于未激活
curl -sk -o /dev/null -w 'activation-gate %{http_code}\n' --noproxy '*' \
     --resolve "$LH:443:$LAUNCHER_IP" -b "$CK" \
     "https://$LH/action/get-accounts/launcher/0000"
# 期望: 403 + "Please confirm your account by email"

# ==== 3B) 激活必需区域：全自动收信 + 激活 + 免验证码登录 ====
# 邮箱侧（mail.tm 标准 API，实测 fldubai.com 等免费域可收）：
#   POST https://api.mail.tm/accounts   {"address":"<EMAIL>","password":"<mailpass>"}
#   POST https://api.mail.tm/token      {"address":"<EMAIL>","password":"<mailpass>"}  -> token
#   GET  https://api.mail.tm/messages   -H "Authorization: Bearer <token>"
#   GET  https://api.mail.tm/messages/<id>                                      -> 正文
#
# 从正文取两样东西：
#   Пароль: <系统生成的密码>
#   https://<main-domain>/activate/<token>
#
# MAILPASS="<系统生成的密码>"
# ACTIVATE="https://<main-domain>/activate/<token>"
# curl -sk --noproxy '*' --resolve "$MH:443:$MAIN_IP" "$ACTIVATE" | grep -o 'Аккаунт активирован'
#
# 用系统密码登录（captcha 仍然传空）：
# curl -sk --noproxy '*' --resolve "$LH:443:$LAUNCHER_IP" -b "$CK" -c "$CK" -D - \
#      -X POST "https://$LH/action/account/auth" \
#      -H 'Content-Type: application/x-www-form-urlencoded' \
#      --data-urlencode "email=$EMAIL" --data-urlencode "password=$MAILPASS" \
#      --data-urlencode "captcha="
# 期望: 200 [true,"Авторизация прошла успешно"] + Set-Cookie launcher_session=...; domain=<main-domain>
#
# TICKET=$(curl -sk --noproxy '*' --resolve "$LH:443:$LAUNCHER_IP" -b "$CK" \
#          "https://$LH/action/get-ticket" | tr -d '"')

# ==== 4) 用票据换主站受信会话（不要 -L，要看清 303 + Set-Cookie） ====
curl -sk --noproxy '*' --resolve "$MH:443:$MAIN_IP" \
     -D - -o /dev/null "https://$MH/auth/$TICKET"
# 期望:
#   HTTP/1.1 303 See Other
#   Location: /account/index
#   Set-Cookie: PLAY_SESSION=...-trusted=true&fp=...&email=<注册邮箱>&ts=...

PS=$(curl -sk --noproxy '*' --resolve "$MH:443:$MAIN_IP" \
     -D - -o /dev/null "https://$MH/auth/$TICKET" \
     | grep -i '^set-cookie: PLAY_SESSION=' | sed 's/^[Ss]et-[Cc]ookie: //I;s/;.*//')

# ==== 5) 验证会话可用 ====
curl -sk --noproxy '*' --resolve "$MH:443:$MAIN_IP" \
     -H "Cookie: $PS" "https://$MH/account/index" -o acc.html -w 'account %{http_code} %{size_download}B\n'
# 期望: 200（面板约 37–39KB），页面含注册邮箱 / 余额 / 充值 / 商店侧栏
grep -o "$EMAIL" acc.html | head -1

# ==== 6) 已知限制（预期被拦，不是失败） ====
curl -sk --noproxy '*' --resolve "$MH:443:$MAIN_IP" -b "$PS" \
     -X POST "https://$MH/account/create" -D - -o /dev/null | grep -i PLAY_FLASH
# 期望: PLAY_FLASH=...error=Аккаунт должен быть активирован（未激活账号）

# ==== 7) 登录侧边界（实测，别当爆破通道用） ====
# 同一出口 IP 连续登录失败 → 403
#   "Слишком много неудачных попыток авторизации, подождите 15 минут."
# 以下 6 种伪造头均不改变计数键（全部无效）：
#   X-Forwarded-For / X-Real-IP / CF-Connecting-IP /
#   True-Client-IP / Forwarded / X-Client-IP
# 注册与 get-ticket 侧则无验证码、无频率限制，可批量建号。

rm -f "$CK"
# 清理: 删除本次创建的测试账号（若后台可删），并记录 EMAIL 以便对账。