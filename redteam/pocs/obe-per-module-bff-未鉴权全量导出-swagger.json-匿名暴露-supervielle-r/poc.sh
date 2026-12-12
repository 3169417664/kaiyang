#!/usr/bin/env bash
# 通用化：模块 BFF 未鉴权导出探测
HOST="$1"; MOD="$2"
B="https://$HOST/obe/modulos/$MOD/api/v1.0"
curl -sk -H 'Accept: application/json' "$B/swagger.json" -o sw.json -w 'swagger %{http_code} %{size_download}\n'
python3 - <<'PY'
import json
d=json.load(open('sw.json'))
for p,ops in d.get('paths',{}).items():
    for m,o in ops.items(): print(m.upper(),p,'|',o.get('summary',''))
PY
# 按 swagger 中找到的 *-archivo 端点逐个尝试 csv/xlsx
curl -sk -H 'Accept: text/csv' "$B/cobros-sin-identificar-archivo?page=1&count=1000" -o all.csv -w 'csv %{http_code} %{size_download}\n'