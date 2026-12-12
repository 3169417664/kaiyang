#!/usr/bin/env bash
# DrixPay api-c 实例：匿名取码 -> 免邀请码注册/登录 -> 读自身数据面
# 用法: MAIL='xxx@your-tempmail.tld' bash drixpay_apic_open_register.sh
# 依赖: curl；邮箱需自行创建并手工填入收到的 6 位码
set -u
BASE="${BASE:-https://api-c.drixpay.com}"
MAIL="${MAIL:?need MAIL env}"

echo "[*] 1) 匿名拉 OpenAPI 契约"
curl -sS --noproxy '*' "$BASE/api/openapi.json" -o openapi.json
python3 - <<'PY'
import json
d = json.load(open("openapi.json"))
print("openapi:", d.get("openapi"), "| paths:", len(d.get("paths", {})))
print("securitySchemes:", json.dumps(d.get("components", {}).get("securitySchemes", {})))
PY

echo "[*] 2) 匿名请求注册/登录验证码 -> $MAIL"
curl -sS --noproxy '*' "$BASE/api/email/code?email=${MAIL}&event=register-login"; echo

read -rp "[?] 输入邮件里收到的 6 位码: " CODE

echo "[*] 3) 免邀请码注册即登录 (不带 invite_code)"
RESP=$(curl -sS --noproxy '*' -X POST "$BASE/api/user/register/login" \
  -H 'Content-Type: application/json' \
  -d "{\"email\":\"${MAIL}\",\"captcha\":\"${CODE}\",\"register_type\":\"email\"}")
echo "$RESP" | head -c 400; echo

TOKEN=$(printf '%s' "$RESP" | python3 -c 'import sys,json;print(json.load(sys.stdin).get("data",{}).get("token",""))')
[ -n "$TOKEN" ] || { echo "[-] 未拿到 token"; exit 1; }

echo "[*] 4) 读自身数据面"
curl -sS --noproxy '*' "$BASE/api/user/usertoken" -H "Authorization: Bearer $TOKEN"; echo

echo "[*] 5) 负控：同 token 打另一实例（预期 401，证明不共享用户库）"
curl -sS --noproxy '*' 'https://tet.tet001.com/api/user/mine' -H "Authorization: Bearer $TOKEN"; echo
