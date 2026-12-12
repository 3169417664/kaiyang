#!/usr/bin/env bash
# 用法: ./verify_tg_bots.sh tokens.txt
# tokens.txt 每行一个 <bot_id>:<secret>（来自 getSiteSetting 的 tg_login_boot[].token）
# 只做无副作用 GET：getMe / getMyCommands / getWebhookInfo / getUpdates
set -u
API="https://api.telegram.org/bot"

while IFS= read -r T; do
  [ -z "$T" ] && continue
  echo "================ $T"
  me=$(curl -s --max-time 15 "${API}${T}/getMe")
  echo "[getMe] $me"
  echo "$me" | grep -q '"ok":true' || { echo "  -> 无效/已 revoke，跳过"; continue; }
  echo "[getMyCommands] $(curl -s --max-time 15 "${API}${T}/getMyCommands")"
  echo "[getWebhookInfo] $(curl -s --max-time 15 "${API}${T}/getWebhookInfo")"
  echo "[getUpdates] $(curl -s --max-time 15 "${API}${T}/getUpdates")"
  sleep 0.5
done < "$1"

# 判据：
#   getMe ok:true                      -> 凭据有效（未被 revoke）
#   getMyCommands 含 login/verify/balance/withdraw -> 承载业务，接管即接管该租户 TG 侧账号入口
#   getWebhookInfo url 指向第三方/可覆写 -> 可用 setWebhook 劫持回调（只判定，不执行覆写）
#   getUpdates 返回 409 while webhook is active -> webhook 已设置，属正常
# 红线：不要调用 setWebhook / sendMessage / deleteWebhook，那是变更操作。