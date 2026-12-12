#!/usr/bin/env python3
# 用法: python3 extract_payout_endpoints.py main.js
import re, sys, json
s = open(sys.argv[1], encoding="utf-8", errors="ignore").read()
paths = sorted(set(re.findall(r"[\"'](/player/[A-Za-z0-9_\-./{}$:]+)[\"']", s)))
kw = ("purchase", "redemption", "withdraw", "deposit", "payment", "disbursement",
      "paysafe", "vivamo", "skrill", "bank", "kyc", "balance")
focus = [p for p in paths if any(k in p.lower() for k in kw)]
print("all /player/*:", len(paths))
print("payment-related:", len(focus))
for p in focus: print(" ", p)
# provider 枚举
for m in re.finditer(r"e\.(RUBY_PROCESSING|PAYSAFE|TEST_PROCESSOR|VIVAMO|MOCK_PROCESSOR)=\"([^\"]+)\"", s):
    print("provider:", m.group(1), "=", m.group(2))
# 密钥规则
for name, pat in {
    "pk_live": r"pk_live_[A-Za-z0-9]{8,}",
    "sk_live": r"sk_live_[A-Za-z0-9]{8,}",
    "aws_access_key": r"AKIA[0-9A-Z]{16}",
    "google_api_key": r"AIza[0-9A-Za-z_\-]{35}",
    "jwt": r"eyJ[A-Za-z0-9_\-]{10,}\.[A-Za-z0-9_\-]{10,}\.[A-Za-z0-9_\-]{5,}",
}.items():
    f = set(re.findall(pat, s))
    print(f"secret[{name}] count={len(f)}")
# 关键：找 axios 调用点，拿到 body 结构
for ep in focus:
    i = s.find('"' + ep + '"')
    if i > 0:
        print("\n---", ep, "---")
        print(s[max(0, i-260):i+160].replace("\n", " "))
