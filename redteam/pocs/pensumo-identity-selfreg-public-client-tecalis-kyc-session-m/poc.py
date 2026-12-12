# Pensumo identity → BFF → Tecalis ms-kyc 匿名 KYC 会话自助签发链
# 复现环境：ARTEX 工作机 python3 + curl_cffi（直连；无需 ES 出口）
# 说明：凭据/签发物一律脱敏；示例 DNI 99999999R 为演示用测试件

import json, base64, hashlib, os, re, secrets, urllib.parse
from curl_cffi import requests as creq

IDP   = "https://pensumoidentity.ibercaja.es"
BFF   = "https://pensumosandbox.ibercaja.es"   # BFF 直连域
KYC   = "https://ms-kyc.identity.tecalis.com"
REDIR = "es.ibercaja.pensumoapp:/authenticated"
CID   = "Pensumo.App"

s = creq.Session(impersonate="chrome131")   # 关代理 / 关 trust_env 视环境而定

# ---------- 1) 注册页：取防伪 token ----------
r = s.get(f"{IDP}/Account/Register")
af = re.search(r'name="__RequestVerificationToken" type="hidden" value="([^"]+)"', r.text).group(1)
print("register page", r.status_code, len(r.text))

# ---------- 2) 自助注册（无邀请码/无 Captcha；不校验邮件）----------
email = "ib" + secrets.token_hex(6) + "@<MAILBOX_DOMAIN>"   # 或自控临时邮箱
pw = "Ib!" + secrets.token_urlsafe(8)
r = s.post(f"{IDP}/Account/RegisterWithoutUsername", data={
    "Email": email, "Password": pw, "ConfirmPassword": pw,
    "__RequestVerificationToken": af,
}, headers={"Content-Type": "application/x-www-form-urlencoded"})
print("register", r.status_code, len(r.text), "ok=", "Cuenta creada" in r.text)
# 判据：200 / ~3.8KB，含 "Cuenta creada con éxito"，Set-Cookie .AspNetCore.Identity.Application + idsrv.session

# ---------- 3) 授权码 + PKCE（公开客户端，无 client_secret）----------
v = secrets.token_urlsafe(48)
ch = base64.urlsafe_b64encode(hashlib.sha256(v.encode()).digest()).rstrip(b"=").decode()
q = {
    "client_id": CID, "response_type": "code",
    "scope": "openid profile offline_access bff roles email",
    "redirect_uri": REDIR,
    "code_challenge": ch, "code_challenge_method": "S256",
    "state": secrets.token_hex(8), "nonce": secrets.token_hex(8),
}
r = s.post(f"{IDP}/connect/authorize", data=q, allow_redirects=False)
print("authorize", r.status_code, r.headers.get("Location", "")[:120])
code = urllib.parse.parse_qs(urllib.parse.urlparse(r.headers["Location"]).query)["code"][0]

# ---------- 4) 换 access_token（含 bff scope 是硬条件）----------
r = s.post(f"{IDP}/connect/token", data={
    "grant_type": "authorization_code", "code": code,
    "redirect_uri": REDIR, "client_id": CID, "code_verifier": v,
})
tok = r.json(); at = tok["access_token"]
print("token", r.status_code, "scope_has_bff=", "bff" in tok.get("scope", ""))
# 期望 200 {"access_token":...,"id_token":...,"refresh_token":...,"expires_in":30000}

# ---------- 5) BFF 换 Tecalis authToken（只认 Bearer access_token）----------
r = s.get(f"{BFF}/bff/api/clients/tecalis/IndentityToken",
          headers={"Authorization": f"Bearer {at}", "Accept": "application/json"})
print("IndentityToken", r.status_code, len(r.content))
auth_token = r.json()["authToken"]; auth_id = r.json()["authId"]
# 期望 200 / ~646B {"authToken":"<572 chars>","authId":"<46 chars>"}
# 失败对照：旧 token→401/0B；X-Api-Key 载体→401；POST→405；/IdentityToken→404

# ---------- 6) ms-kyc /login 建立全新 KYC 操作会话 ----------
r = s.post(f"{KYC}/login", json={"auth_token": auth_token})
print("kyc login", r.status_code, r.json().get("message"))
jwt = r.json()["jwt"]; op_uuid = r.json()["uuid"]
# 期望 200 {"code":200,"message":"Login correcto","jwt":...,"uuid":...,"apiKey":...}
# 若 400 "Ya existe una operación con estado final"：换新注册账号/新 authToken

# ---------- 7) 提交证件影像：OCR 有回显 ----------
img_b64 = base64.b64encode(open("test_dni_back.jpg", "rb").read()).decode()
r = s.post(f"{KYC}/validation",
           headers={"Authorization": f"Bearer {jwt}"},
           json={"method": "ReadMrz", "img": img_b64})
print("ReadMrz", r.status_code, r.json().get("data", {}).get("identifier"))
# 期望 200 {"code":200,"message":"Lectura correcta","data":{"identifier":...},"result":true}

# 8) 上传影像并持久化
r = s.post(f"{KYC}/validation", headers={"Authorization": f"Bearer {jwt}"},
           json={"method": "Images", "img": img_b64})
print("Images", r.status_code, r.text[:80])

# ---------- 9) 经 alt-customer 取回预签名 URL 并下载 ----------
r = s.post(f"{KYC}/alt-customer", json={"auth_token": auth_token})
d = r.json()["data"]
print("alt-customer", r.status_code, "customer=", d.get("customer"), "op=", d.get("op_uuid"))
url = d["images"]["ReadMrz"][0]
g = s.get(url)
print("image", g.status_code, len(g.content), g.headers.get("Content-Type"),
      hashlib.sha256(g.content).hexdigest()[:16])
# 期望 200 / image/jpeg / sha256 与上传原件一致

# ---------- 10) 负向枚举（别浪费时间）----------
# 带 jwt GET /document /documents /image /images /op/{uuid} /operation/{uuid}
#          /customer /config /status → 全 404/0B
# 影像只会经 /alt-customer 下发的 storage.googleapis.com 预签名 URL 取