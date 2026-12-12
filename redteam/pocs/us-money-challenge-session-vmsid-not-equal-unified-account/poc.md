# us.money.com 挑战会话 ≠ money.com 统一账户（VMSID vs __mut）

## 结论
- 挑战登录 `POST https://us.money.com/challenges/homebuyer/challenge_sessions` 只发 `VMSID=...; domain=.money.com` 与宿主型 `_web_rds_session`（us.money.com），**不发 `__mut`**。
- `POST https://money.com/user/api/whoami`（`Content-Type: application/json`，body `{}`）**只认 cookie `__mut`（JWT）**：
  - 无 cookie / 仅 VMSID / 带挑战全 cookie → 全部 `200 / 40B` `{"status":"fail","error":"Empty token."}`
  - 合法 `__mut` → `200 / 155B` `{"status":"success","data":{"email":...}}`
- `POST https://us.money.com/user/api/whoami` → `200 / 3B` `N/A`（无此能力）
- ⇒ 挑战侧 `VMSID` 无法换取 money.com 统一账户权限，挑战身份与统一账户**不等价**。

## 三点复核（供参照，不要重测）
1. reset_password：带 A 会话 POST `/ft_challenge_users/reset_password?challenge_name=homebuyer`，三变体 `不带 token` / `reset_password_token=`(空) / `A会话+B邮箱+随机token`，均 `200/49B {"code":404,"msg":"Invalid reset password token"}`；复核 A 原密码仍 200 登录、新口令 400 ⇒ 无改密。
2. paid/pcuid/uuid：sign-up 隐藏字段可填；A(paid=true)/B(paid=false) 各 GET `/challenge/homebuyer/day-5` 均 `200/59602B`，fold-diff 仅 now/uuid/server_timestamp/authenticity_token；locked/unlock/price=0；无 PROBE-PCUID/PROBE-UUID 回显 ⇒ 无门控、无归因面。
3. 造号/登录阳性面仍成立（免 CSRF/免验证码/不验邮箱），但属既有 kb 704/827，勿重测。

## 用法
想验证“挑战会话能否打主站账户 API”时，直接用 `POST https://money.com/user/api/whoami` + `{}`，看是否 40B Empty token；带 __mut 才可能 155B success。不要再花轮次测 VMSID。
