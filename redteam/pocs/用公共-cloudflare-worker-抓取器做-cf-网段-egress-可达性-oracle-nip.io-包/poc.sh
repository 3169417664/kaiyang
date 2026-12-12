#!/bin/bash
# CF-egress reachability oracle via public Cloudflare Worker + nip.io
U="Mozilla/5.0"
enc(){ python3 -c 'import urllib.parse,sys;print(urllib.parse.quote(sys.argv[1],safe=""))' "$1"; }
q(){ printf '%-45s ' "$1"; curl -s --max-time 35 -A "$U" "https://md.dhr.wtf/?url=$(enc "$1")" -w ' [http=%{http_code} t=%{time_total}]' | tr -d '\n' | head -c 240; echo; sleep 1; }
# 1) controls first
q "http://185.199.108.153.nip.io/"    # expect 404 (GitHub Pages real response)
q "https://185.199.108.153.nip.io/"   # expect 526 (TCP ok, TLS cert mismatch)
# 2) targets
for ip in "$@"; do q "http://$ip.nip.io/"; q "https://$ip.nip.io/"; done