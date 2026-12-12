#!/usr/bin/env bash
# TipRanks marketsv3 /api/details/* 零鉴权行情数据批量导出（finding#176 复现脚本）
# 用法: UA="Mozilla/5.0 ..." OUT="./out" bash tipranks_marketsv3_details_unauth_export.sh
set -u
UA="${UA:-Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36}"
BASE="${BASE:-https://marketsv3.tipranks.com}"
OUT="${OUT:-./out}"; mkdir -p "$OUT"

echo "[*] 1) 冒烟：逗号 ticker 数组，零鉴权"
curl -s -A "$UA" -o "$OUT/smoke.json" -w 'smoke %{http_code} %{size_download}\n' \
  "$BASE/api/details/getstockdetailsasync?id=AAPL,MSFT,GOOG"
python3 - "$OUT/smoke.json" <<'PY'
import json,sys
try:
    d=json.load(open(sys.argv[1]))
    n=len(d) if isinstance(d,list) else 1
    k=list((d[0] if isinstance(d,list) else d).keys())
    print("  records=",n,"fields=",len(k))
    print("  sample keys=",k[:15])
except Exception as e:
    print("  parse fail:",e)
PY

echo "[*] 2) 全量枚举：A-Z + AA-ZZ + AAA-ZZZ(=18278) 分 13 批 / 每批 1500"
python3 - "$BASE" "$UA" "$OUT" <<'PY'
import sys,json,urllib.request,urllib.parse,string,os,csv
from itertools import product
base,ua,out=sys.argv[1],sys.argv[2],sys.argv[3]
syms=[]
for n in (1,2,3):
    syms += [''.join(p) for p in product(string.ascii_uppercase, repeat=n)]
print("  symbol space =",len(syms))
seen={}
BATCH=1500
for i in range(0,len(syms),BATCH):
    chunk=syms[i:i+BATCH]
    url=base+"/api/details/getstockdetailsasync?id="+urllib.parse.quote(",".join(chunk))
    req=urllib.request.Request(url,headers={"User-Agent":ua})
    try:
        with urllib.request.urlopen(req,timeout=60) as r:
            body=r.read(); code=r.status
    except Exception as e:
        print("  batch",i,"ERR",e); continue
    try:
        arr=json.loads(body)
    except Exception:
        print("  batch",i,code,"non-json",len(body)); continue
    got=0
    for o in (arr if isinstance(arr,list) else [arr]):
        t=(o or {}).get("ticker")
        if t: seen[t]=o; got+=1
    print(f"  batch {i//BATCH+1:2d} {code} {len(body):>8}B real_tickers={got} cum_unique={len(seen)}")
json.dump(seen,open(os.path.join(out,"stockdetails_export.json"),"w"))
if seen:
    keys=sorted({k for v in seen.values() for k in v})
    with open(os.path.join(out,"stockdetails_export.csv"),"w",newline="") as f:
        w=csv.DictWriter(f,fieldnames=keys); w.writeheader()
        for t,v in seen.items(): w.writerow(v)
print("  TOTAL unique tickers =",len(seen),"cols =",len(next(iter(seen.values()))) if seen else 0)
PY

echo "[*] 3) 历史价格：单请求十年分钟级"
curl -s -A "$UA" -o "$OUT/hist_MSFT.json" -w 'hist %{http_code} %{size_download}\n' \
  "$BASE/api/details/GetHistoricalStockPricesAsync?ticker=MSFT&startTime=2016-01-01&endTime=2026-11-09"
python3 - "$OUT/hist_MSFT.json" <<'PY'
import json,sys
try:
    d=json.load(open(sys.argv[1]))
    rows=d if isinstance(d,list) else d.get("data") or d.get("rows") or d
    print("  hist records =",len(rows))
except Exception as e: print("  hist parse fail:",e)
PY

echo "[*] 4) 榜单矩阵 countryId 1/2/3 x category"
for c in 1 2 3; do
  for cat in PercentGainers PercentLosers PercentActive; do
    curl -s -A "$UA" -o /dev/null -w "  movers c=$c $cat %{http_code} %{size_download}\n" \
      "$BASE/api/details/GetTop10Movers?countryId=$c&category=$cat"
  done
done

echo "[*] 完成，产物在 $OUT"