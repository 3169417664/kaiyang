#!/usr/bin/env bash
# TipRanks External API —— 部分批量端点非预期导出（finding#175 复现脚本）
# 用法: UA="Mozilla/5.0 ..." BASE=https://tr-external-api-wa.azurewebsites.net bash tipranks_external_api_unauth_export.sh
set -u
UA="${UA:-Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36}"
BASE="${BASE:-https://tr-external-api-wa.azurewebsites.net}"
OUT="${OUT:-./out}"; mkdir -p "$OUT"

echo "[*] 1) Swagger 入口跳转（api.tipranks.com/swagger）"
curl -sI -A "$UA" https://api.tipranks.com/swagger | grep -iE '^(HTTP/|location:)'

echo "[*] 2) 拉 Swagger 文档"
curl -s -A "$UA" -o "$OUT/swagger.json" -w 'swagger %{http_code} %{size_download}\n' "$BASE/swagger/docs/v1"
python3 - "$OUT/swagger.json" <<'PY'
import json,sys
d=json.load(open(sys.argv[1]))
print("title:",d.get('info',{}).get('title'),"paths:",len(d.get('paths',{})),"securityDefinitions:",d.get('securityDefinitions'))
PY

echo "[*] 3) 无 Authorization 头批量导出"
curl -s -A "$UA" -o "$OUT/EVIDENCE_universe.json" -w 'OverviewUniverse %{http_code} %{size_download}\n' \
  "$BASE/api/Stocks/OverviewUniverse?page=1&pageSize=10000"
curl -s -A "$UA" -o "$OUT/EVIDENCE_insiders.json" -w 'Insiders/Livefeed %{http_code} %{size_download}\n' \
  "$BASE/api/Insiders/Livefeed?num=1000"
for p in /api/Stocks/TickersAlias /api/Stocks/SectorConsensus; do
  curl -s -A "$UA" -o /dev/null -w "$p %{http_code} %{size_download}\n" "$BASE$p"
done

echo "[*] 4) 对照：同 host 需鉴权端点，应为 401"
curl -s -A "$UA" -w '  <- Analysts/AAPL %{http_code}\n' "$BASE/api/Analysts/AAPL"

echo "[*] 5) 统计导出规模"
python3 - "$OUT" <<'PY'
import json,sys,os
d=sys.argv[1]
try:
    u=json.load(open(os.path.join(d,'EVIDENCE_universe.json')))
    print("universe count =", u.get('count'), "keys =", list((u.get('data') or [{}])[0].keys()))
except Exception as e: print("universe parse fail:",e)
try:
    i=json.load(open(os.path.join(d,'EVIDENCE_insiders.json')))
    print("insiders records =", len(i), "keys =", list(i[0].keys()) if i else None)
except Exception as e: print("insiders parse fail:",e)
PY