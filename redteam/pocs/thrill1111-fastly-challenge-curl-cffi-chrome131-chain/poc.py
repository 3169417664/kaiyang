# 判据链（2026-11-14 实测，i2684）
- 裸 curl（含 --http1.1、伪造 UA/Referer、Connection: Upgrade + Upgrade: h2c/websocket、伪造 x-thrill-challenge-verified:1 + 伪造 thrill-visitor-id cookie）→ 一律 403 {"error":"request_denied"}（KB 的 Cloudflare h2c 旁路在 Fastly 上无效）。
- TLS 指纹是第一道门：curl_cffi impersonate=chrome131 即可穿过 Fastly（裸 TLS 也会偶发 429 rate_limit_exceeded，冷却约 60s）。
- 挑战会话绑定：请求前必须先 GET https://thrill1111.com/ 收 thrill-visitor-id cookie，再用同一 Session 发 API 请求；否则即使 chrome131 也 403。
- 登录请求体只放 email/password 两个字段；多一个 username 字段会触发 Fastly WAF 403。

# 完整链路
```python
from curl_cffi import requests
s = requests.Session(impersonate="chrome131")
H = {"Origin":"https://thrill1111.com","Referer":"https://thrill1111.com/","Content-Type":"application/json"}
s.get("https://thrill1111.com/", timeout=30)                       # 收 visitor cookie
r1 = s.post("https://api.thrill1111.com/v1/auth/register", headers=H, data='{"email":"<新邮箱>","password":"<口令>"}')  # 200
r2 = s.post("https://api.thrill1111.com/v2/auth/login", headers=H, data='{"email":"<邮箱>","password":"<口令>"}')  # 200, Set-Cookie token=<JWT>
tok = s.cookies.get("token")  # Stytch JWT, role=PLAYER, 30 天
AH = {"Authorization":"Bearer "+tok, **H}
```
# 出款接口（提现链路入口）
POST /fiat/v1/players/self/withdrawals  body {"amount":N,"currency":"USD"}
- 后端：FiatWithdrawalController.initializePraxisCashierWithdrawalFlow(PlayerWithdrawalInitRequest)，Praxis Cashier 代付通道
- 缺 amount/currency → method_argument_not_valid（NotNull 回显逐字段）
- 前置：需对应币种 Wallet + KYC level 1，否则 400 request_body_not_valid (Wallet does not exist / kyc_level_1_required)，回显带玩家 publicId
- GET /v1/auth/state?email=<email> → 200 {"state":"SIGN_IN"}（无需鉴权即可探测账号状态）