import re, base64, requests

URL = "https://<target>/<reg_page>.aspx"
UA = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/131.0.0.0 Safari/537.36"

def hidden(h, n):
    m = re.search(r'name="%s"[^>]*value="([^"]*)"' % re.escape(n), h)
    return m.group(1) if m else ""

def captcha_from_viewstate(vs_b64, node="CapchaValidatortext"):
    raw = base64.b64decode(vs_b64 + "=" * (-len(vs_b64) % 4))
    i = raw.find(node.encode())
    if i < 0:
        return None
    j = i + len(node)
    # .NET string serialization: 0x05 = string type marker, next byte = length
    if j + 1 < len(raw) and raw[j] == 0x05:
        n = raw[j + 1]
        return raw[j + 2:j + 2 + n].decode("latin1")
    return None

s = requests.Session(); s.trust_env = False
s.headers.update({"User-Agent": UA})
h = s.get(URL, timeout=40, verify=False).text
cap = captcha_from_viewstate(hidden(h, "__VIEWSTATE"))
print("captcha =", cap)

# 构造与浏览器一致的 POST（字段名 / __EVENTTARGET 从页面 form 抓取）
data = {
    "__EVENTTARGET": "ctl00$MainHolder$btnNext",
    "__EVENTARGUMENT": "",
    "__VIEWSTATE": hidden(h, "__VIEWSTATE"),
    "__VIEWSTATEGENERATOR": hidden(h, "__VIEWSTATEGENERATOR"),
    "__EVENTVALIDATION": hidden(h, "__EVENTVALIDATION"),
    # ... 目标页面的业务字段 ...
    "ctl00$MainHolder$Step1Control$CapchaValidator$TxtCpatcha": cap,
}
r = s.post(URL, data=data, timeout=40, verify=False)
print(r.status_code, len(r.content))