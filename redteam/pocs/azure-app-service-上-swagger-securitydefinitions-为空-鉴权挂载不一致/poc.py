#!/usr/bin/env python3
"""Swagger-driven anonymous authz matrix + bulk export triage.
usage: python3 enum_paths.py https://host/swagger/docs/v1
"""
import json, sys, urllib.request

BASE = sys.argv[1].rsplit('/swagger', 1)[0]
doc = json.load(urllib.request.urlopen(sys.argv[1], timeout=30))
print("title:", doc.get('info', {}).get('title'), "paths:", len(doc['paths']),
      "securityDefinitions:", doc.get('securityDefinitions'))  # 为空 = 高风险信号

SUBS = {'{ticker}': 'AAPL', '{tickers}': 'AAPL,MSFT', '{etf}': 'SPY',
        '{year}': '2026', '{num}': '10', '{expertType}': 'insider',
        '{uid}': '<known_uid>', '{expertUid}': '<known_uid>', '{expertUID}': '<known_uid>'}

def fetch(path):
    for k, v in SUBS.items():
        path = path.replace(k, v)
    req = urllib.request.Request(BASE + path, headers={'User-Agent': 'Mozilla/5.0', 'Accept': 'application/json'})
    try:
        with urllib.request.urlopen(req, timeout=25) as r:
            return r.status, r.read()
    except Exception as e:
        return getattr(e, 'code', 0), b''

open_hits = []
for p, ops in doc['paths'].items():
    if 'get' not in ops:
        continue
    st, body = fetch(p)
    tag = 'OPEN ' if st == 200 else ('401  ' if st == 401 else f'{st}  ')
    print(tag, p, len(body), body[:80])
    if st == 200 and len(body) > 200:
        open_hits.append((p, len(body)))

print("\n== candidate bulk endpoints ==")
for p, n in open_hits:
    print(p, n)
# Next: for each candidate append &pageSize=10000 / &num=100000 to find table cap,
# and harvest internal keys (uid/id/expertUID) from list endpoints to do 2nd-order enumeration.