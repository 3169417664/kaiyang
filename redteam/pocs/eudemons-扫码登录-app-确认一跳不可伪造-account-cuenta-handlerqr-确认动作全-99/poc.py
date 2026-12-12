#!/usr/bin/env python3
# Intent 23458 repro (read-only): QR-login App-confirm endpoint enumeration on eudemons
import ssl, time, json, hashlib, urllib.request, re, base64, os
UA=os.environ.get("ARTEX_UA","Mozilla/5.0")
ctx=ssl.create_default_context(); ctx.check_hostname=False; ctx.verify_mode=ssl.CERT_NONE
def req(url, referer, cookie=None):
    r=urllib.request.Request(url)
    r.add_header("User-Agent",UA); r.add_header("Referer",referer)
    if cookie: r.add_header("Cookie",cookie)
    try:
        with urllib.request.urlopen(r,timeout=25,context=ctx) as resp:
            return resp.status, resp.headers, resp.read()
    except urllib.error.HTTPError as e:
        return e.code, e.headers, e.read()
# 1) issue token
s,h,b=req("https://account.eudemons.com/v3/HandlerQr/Create.ashx?SiteFlag=0&rnd=%d"%int(time.time()*1000),
          "https://account.eudemons.com/v3/index.htm")
tok=""
for c in (h.get_all("Set-Cookie") or []):
    m=re.match(r'\s*AqUserCenterQRLogin=([^;]+)',c)
    if m: tok=m.group(1)
print("TOKEN",tok, base64.b64decode(tok+"==").decode('latin1'))
# 2) poll (baseline 40202)
s,h,b=req("https://account.eudemons.com/v3/HandlerQr/Default.ashx?Action=QrCodeCheck&Business=Common&Rnd=1&CallBack=?",
          "https://account.eudemons.com/v3/index.htm","AqUserCenterQRLogin="+tok)
print("CHECK",s,b[:200])
# 3) confirm-action probes -> 999
for act in ["QrCodeConfirm","QrCodeScan","QrCodeScanConfirm","QrCodeLoginConfirm"]:
    s,h,b=req("https://account.eudemons.com/v3/HandlerQr/Default.ashx?Action=%s&Business=Common&SiteFlag=0&Rnd=1&CallBack=?"%act,
              "https://account.eudemons.com/v3/index.htm","AqUserCenterQRLogin="+tok)
    print(act,s,len(b),b[:160])
    time.sleep(8)
# 4) decode QR (needs cv2): equal to token
