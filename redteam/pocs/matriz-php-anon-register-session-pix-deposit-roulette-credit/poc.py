#!/usr/bin/env python3
# matriz 系 PHP 资金盘：匿名注册 → 会员会话 → 真实 PIX 收款单 / 转盘现金入账
# 依赖: requests
import sys, requests
requests.packages.urllib3.disable_warnings()

BASE        = "https://<HOST>"          # 例: https://<target-host>
SITE        = "<siteCode>"              # 例: 7920
CUR         = "BRL"                     # 该租户启用币种
STATIC_TOKEN = "<public staticToken>"   # /hall/api/gohal/getSysInfo?os_type=4 的 data.token，或前端内联配置
PHONE       = "<11-digit-phone>"
PWD         = "<password>"

s = requests.Session()
s.trust_env = False      # 有系统代理时必须：否则代理页会造出假 200
s.verify = False

H = {"siteCode": SITE, "currency": CUR, "x-data-mode": "plain",
     "token": STATIC_TOKEN, "Content-Type": "application/json"}

# ---------- 1) 无验证码注册，拿会员会话 ----------
r = s.post(f"{BASE}/hall/api/member/register", headers=H,
           json={"mobilePhoneNumber": PHONE, "passwd": PWD, "registerType": 0}, timeout=20)
print("[register]", r.status_code, r.text[:300])
tok = s.cookies.get("token_user")
print("[token_user]", tok)
if not tok:
    sys.exit("no session cookie")

# ---------- 2) 创建真实 PIX 收款单（带会话；匿名应 401 NO_SESSION） ----------
r = s.post(f"{BASE}/api/matriz/deposit-create.php",
           json={"amount": 37.5, "tracking": {}}, timeout=20)
print("[deposit]", r.status_code, r.text[:600])
try:
    d = r.json()
    cid = d.get("correlationID"); br = d.get("brCode")
except Exception:
    d, cid, br = {}, None, None

# ---------- 3) brCode CRC16-CCITT-FALSE 自校验 ----------
def crc16_ccitt_false(data: bytes) -> str:
    crc = 0xFFFF
    for b in data:
        crc ^= b << 8
        for _ in range(8):
            crc = ((crc << 1) ^ 0x1021) & 0xFFFF if crc & 0x8000 else (crc << 1) & 0xFFFF
    return f"{crc:04X}"

if br:
    body, tail = br[:-4], br[-4:]
    print("[brCode] len=%d calc=%s tail=%s match=%s"
          % (len(br), crc16_ccitt_false(body.encode()), tail,
             crc16_ccitt_false(body.encode()) == tail))

# ---------- 4) 订单状态（匿名可轮询） ----------
if cid:
    r = requests.get(f"{BASE}/api/v1/check-status.php",
                     params={"transacao_id": cid}, verify=False, timeout=20)
    print("[status]", r.status_code, r.text[:200])

# ---------- 5) 转盘：中奖金额真实写入 balance（每账号每 24h 一次） ----------
r = s.post(f"{BASE}/api/matriz/roulette.php?action=spin", timeout=20)
print("[spin]", r.status_code, r.text[:300])