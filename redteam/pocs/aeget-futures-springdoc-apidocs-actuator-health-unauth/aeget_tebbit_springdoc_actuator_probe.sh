#!/usr/bin/env bash
# AEGET / Tebbit 白标合约行情网关：springdoc v3/api-docs + swagger2 v2/api-docs + actuator/health 未授权探测
# 用法: bash probe.sh https://TARGET [/futures/fapi/market]
# 实测: aeget.com  /futures/fapi/market  -> 48 条路径
#       tebbit.io  /futures/{fapi,dapi}/market -> 44 条路径（两份文档内容一致）
set -u
BASE="${1:-https://tebbit.io}"
PFX="${2:-/futures/fapi/market}"
UUID=$(cat /proc/sys/kernel/random/uuid 2>/dev/null || python3 -c 'import uuid;print(uuid.uuid4())')

# 平台头：有的部署校验 tenantId/asi-uuid，缺了会被网关拦成 4xx；sign 一般可省
HDR=(-H "platform: web" -H "version: 1.0.0" -H "lang: en" -H "tenantId: 4" -H "asi-uuid: ${UUID}")
UA=(-A "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36")

echo "== [0] 前缀层对照（fapi / dapi 同服务双前缀；user/trade 段做阴性对照）=="
for pfx in /futures/fapi/market /futures/dapi/market /futures/fapi/user /futures/fapi/trade; do
  curl -sk --path-as-is "${UA[@]}" -o /dev/null \
    -w "%{http_code} %{size_download}B  ${pfx}/v3/api-docs\n" "${BASE}${pfx}/v3/api-docs"
done

echo "== [1] 文档 / UI / actuator 候选路径（v3 与 swagger2 都试）=="
for p in /v3/api-docs /v2/api-docs /v3/api-docs/swagger-config /swagger-ui/index.html /swagger-ui.html /actuator /actuator/health; do
  curl -sk --path-as-is "${HDR[@]}" "${UA[@]}" -o /dev/null \
    -w "%{http_code} %{size_download}B ${p}\n" "${BASE}${PFX}${p}"
done

echo "== [2] 拉取文档全文（openapi 3 与 swagger 2.0 都收）=="
curl -sk --path-as-is "${HDR[@]}" "${UA[@]}" "${BASE}${PFX}/v3/api-docs" -o api-docs.json
curl -sk --path-as-is "${HDR[@]}" "${UA[@]}" "${BASE}${PFX}/v2/api-docs" -o api-docs-v2.json
python3 - <<'PY'
import json, os
for f in ('api-docs.json', 'api-docs-v2.json'):
    if not os.path.exists(f) or os.path.getsize(f) == 0:
        print(f'{f}: 空'); continue
    try:
        d = json.load(open(f))
    except Exception as e:
        print(f'{f}: 不是 JSON（SPA 兜底/被拦）: {e}'); continue
    ver = d.get('openapi') or d.get('swagger')
    print(f'--- {f}  spec={ver}  bytes={os.path.getsize(f)}')
    print('    info   :', d.get('info'))
    print('    servers:', d.get('servers') or d.get('host'))
    paths = d.get('paths', {})
    print('    paths  :', len(paths))
    for p, v in paths.items():
        for m in v:
            if m.startswith('x-') or m == 'parameters':
                continue
            print(f'      {m.upper():6s} {p}')
PY

echo "== [3] actuator/health 判据（200 + status UP 即成立）=="
curl -sk --path-as-is "${HDR[@]}" "${UA[@]}" "${BASE}${PFX}/actuator/health"; echo

echo "== [4] 其余 actuator 端点（预期 400/401/404；200 则为更高危泄露）=="
for e in env beans heapdump mappings configprops threaddump loggers metrics prometheus; do
  code=$(curl -sk --path-as-is -o /dev/null -w "%{http_code}" "${BASE}${PFX}/actuator/${e}")
  echo "actuator/${e} -> ${code}"
done

echo "== [5] 文档内敏感命名空间统计 + 零凭据只读探测（别打写接口）=="
python3 - <<'PY'
import json, os, re
KEY = re.compile(r'(public|user/|admin/|feign|config|detail|list|export|settings)', re.I)
for f in ('api-docs.json', 'api-docs-v2.json'):
    if not os.path.exists(f) or os.path.getsize(f) == 0:
        continue
    d = json.load(open(f))
    paths = list(d.get('paths', {}).keys())
    print(f'[{f}] admin={sum("admin" in p for p in paths)} feign={sum("feign" in p for p in paths)} public={sum("/public" in p for p in paths)}')
    for p in [x for x in paths if KEY.search(x)]:
        print('  ', p)
PY
