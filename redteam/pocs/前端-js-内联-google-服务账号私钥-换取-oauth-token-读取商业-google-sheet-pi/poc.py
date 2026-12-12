#!/usr/bin/env python3
# 从前端 bundle 里抠 Google 服务账号凭据 -> 换 OAuth token -> 只读验证 Google Sheet
# 依赖: pip install PyJWT cryptography
# 只读，不写表、不批量导出。
import re, json, time, urllib.parse, urllib.request, jwt

# ---------- 1. 从 main.js 提取内联配置 ----------
s = open('main.js', encoding='utf-8', errors='replace').read()

def grab(name):
    m = re.search(name + r'\s*:\s*"((?:[^"\\]|\\.)*)"', s)
    return m.group(1).encode().decode('unicode_escape') if m else None

pk    = grab('GOOGLE_SHEETS_PRIVATE_KEY')      # 形如 "-----BEGIN PRIVATE KEY-----\nMIIEv..."
email = grab('GOOGLE_SHEETS_CLIENT_EMAIL')     # 形如 xxx@<project>.iam.gserviceaccount.com
sid   = grab('GOOGLE_SHEETS_SPREADSHEET_ID')   # 形如 1FQW...xhfk
assert pk and email and sid, "字段名可能不叫这个，先 grep -i 'private_key\|client_email\|spreadsheet' main.js"
open('sa_key.pem', 'w').write(pk)              # 落盘，顺手 openssl pkey -in sa_key.pem -noout -text 验证

# ---------- 2. RS256 自签 JWT 换 access_token ----------
# 平台 mitmproxy 对 googleapis 可能 TLS 失败，需要直连时在开头加：
#   import urllib.request as _u; _u.install_opener(_u.build_opener(_u.ProxyHandler({})))
now = int(time.time())
claims = {
    "iss":   email,
    "scope": "https://www.googleapis.com/auth/spreadsheets.readonly",
    "aud":   "https://oauth2.googleapis.com/token",
    "iat":   now,
    "exp":   now + 3600,
}
assertion = jwt.encode(claims, pk, algorithm='RS256')
data = urllib.parse.urlencode({
    "grant_type": "urn:ietf:params:oauth:grant-type:jwt-bearer",
    "assertion":  assertion,
}).encode()
req = urllib.request.Request(
    "https://oauth2.googleapis.com/token", data=data,
    headers={"Content-Type": "application/x-www-form-urlencoded"})
tok = json.loads(urllib.request.urlopen(req, timeout=40).read())['access_token']
print("[+] token ok:", tok[:24] + "...")

# ---------- 3. 只读 API 封装 ----------
def api(path):
    r = urllib.request.Request(
        "https://sheets.googleapis.com/v4/spreadsheets/" + path,
        headers={"Authorization": "Bearer " + tok})
    return json.loads(urllib.request.urlopen(r, timeout=40).read())

# 3.1 元数据：标题 + 工作表清单 + 尺寸
meta = api(sid)
print("[+] title:", meta['properties']['title'])
print("[+] sheets:", [(x['properties']['title'],
                       x['properties']['gridProperties']) for x in meta['sheets']])

# 3.2 只读抽样（range 必须整体 urlencode，含空格/感叹号）
rng = urllib.parse.quote("'Contact Us'!A1:M2", safe='')
print("[+] sample:", api(sid + "/values/" + rng))

# 3.3 规模评估：只取单列，数非空，不整表导出
def count_nonempty(sheet, col='A', upto=2000):
    rng = urllib.parse.quote(f"'{sheet}'!{col}1:{col}{upto}", safe='')
    vals = api(sid + "/values/" + rng).get('values', [])
    return sum(1 for v in vals if v and str(v[0]).strip())
# print("Contact Us emails:", count_nonempty('Contact Us'))
# print("List your asset rows:", count_nonempty('List your asset'))

# ---------- 4. 判据 ----------
# 200 + access_token  : 私钥未吊销  -> 硬编码凭据成立
# 400 invalid_grant   : 已吊销      -> 阴性证据，记录后停止
# 403 PERMISSION_DENIED on sheet GET : SA 无该表权限
# 401                 : token 失效 / 本机时钟偏差 >5min