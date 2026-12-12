import requests, io, ddddocr
from PIL import Image

UA = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/120 Safari/537.36"
B = "http://www.meishiu.com"
ocr = ddddocr.DdddOcr(show_ad=False)

def probe(user, pwd, tries=10):
    for i in range(tries):
        s = requests.Session(); s.headers['User-Agent'] = UA
        s.get(B + "/admin/index/login.html", timeout=15)
        im = Image.open(io.BytesIO(s.get(B + "/api/index/code.html", timeout=15).content))
        im = im.resize((im.width*2, im.height*2), Image.LANCZOS)
        buf = io.BytesIO(); im.save(buf, format='PNG')
        code = ocr.classification(buf.getvalue())
        r = s.post(B + "/admin/index/login.html",
                   data={"username": user, "password": pwd, "code": code, "dosubmit": "1"},
                   timeout=15, allow_redirects=False)
        if "验证码不正确" in r.text:
            continue                      # 本次没识别对，重取
        return code, r.status_code, r.text[:200], r.headers.get('Set-Cookie', '')
    return None, None, "CAPTCHA_NEVER_PASS", ""

if __name__ == "__main__":
    print(probe("admin", "123456"))