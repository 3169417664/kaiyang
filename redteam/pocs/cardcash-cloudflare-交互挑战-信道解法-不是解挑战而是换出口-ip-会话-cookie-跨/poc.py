import requests, time
UA = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36"
BASE = "https://production-api.cardcash.com"
H = {"User-Agent": UA, "Accept": "application/json",
     "Origin": "https://www.cardcash.com", "Referer": "https://www.cardcash.com/"}

def new(proxy=None):
    s = requests.Session(); s.verify = False; s.trust_env = (proxy is None)
    if proxy: s.proxies = {"http": "http://" + proxy, "https": "http://" + proxy}
    s.headers.update(H); return s

jar = None
for i in range(30):
    s = new("184.75.221.82:3118")   # 或 new() 用平台记录代理逐连接换 IP
    try:
        r = s.post(BASE + "/v3/session", data="{}",
                   headers={"x-cc-app": "g3fzHQ6C3S", "Content-Type": "application/json"}, timeout=20)
    except Exception:
        s.close(); time.sleep(1.5); continue
    if r.status_code == 200:
        jar = s.cookies.get_dict(); break
    s.close(); time.sleep(1.5)

r = s.get(BASE + "/v3/merchants/new/B2B", headers={"x-cc-app": "g3fzHQ6C3S"}, timeout=20)
print(r.status_code, len(r.content), r.text[:80])