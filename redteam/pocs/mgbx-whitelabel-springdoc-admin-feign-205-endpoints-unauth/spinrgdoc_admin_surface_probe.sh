#!/usr/bin/env bash
# 白标合约/现货平台 springdoc 未授权文档泄露 + 后台接口面测绘
# 用法: bash springdoc_admin_surface_probe.sh https://TARGET /futures/fapi/market
set -u
BASE="${1:?TARGET, e.g. https://TARGET}"
PFX="${2:-/futures/fapi/market}"
UUID=$(cat /proc/sys/kernel/random/uuid 2>/dev/null || python3 -c 'import uuid;print(uuid.uuid4())')
HDR=(-H "platform: web" -H "version: 1.0.0" -H "lang: en" -H "tenantId: 4" -H "asi-uuid: ${UUID}")

echo "== [0] 同构建多前端域识别（/pro/p/app/conf 指纹） =="
# 对每个候选域: curl -sk https://$D/pro/p/app/conf | sha256sum
# sha256 相同 => 同一构建；再拉 api-docs 比对路径集（通常只有 servers[0].url 不同）

echo "== [1] 多前缀探 api-docs / swagger-ui / actuator =="
for pfx in "$PFX" /futures/fapi/market /futures/dapi/market /api /; do
  for p in /v3/api-docs /v3/api-docs/swagger-config /swagger-ui/index.html /actuator/health; do
    curl -sk -o /dev/null -w "%{http_code} %{size_download}B  ${pfx}${p}\n" "${BASE}${pfx}${p}"
  done
done

echo "== [2] 拉全文，按 path 前缀 + tags 双口径统计 admin 接口 =="
curl -sk "${HDR[@]}" "${BASE}${PFX}/v3/api-docs" -o api-docs.json
python3 - api-docs.json <<'PY'
import json, sys, os, collections
d = json.load(open(sys.argv[1]))
paths = d.get('paths', {})
print('openapi:', d.get('openapi'), '| paths:', len(paths), '| bytes:', os.path.getsize(sys.argv[1]))
tags = collections.Counter()
admin_path, admin_tag = [], []
for p, v in paths.items():
    if '/admin/' in p:
        admin_path.append(p)
    for m, op in v.items():
        if m.startswith('x-') or m == 'parameters':
            continue
        for t in op.get('tags', []):
            tags[t] += 1
        if 'admin' in ' '.join(op.get('tags', [])):
            admin_tag.append(f'{m.upper():6s} {p}')
print('== tags ==')
for t, c in tags.most_common():
    print(f'  {c:4d} {t}')
print(f'== 路径前缀 /admin/ : {len(admin_path)} 条 ==')
print(f'== tags 含 admin   : {len(admin_tag)} 条 ==')
print('\n'.join(admin_tag))

# 与另一台同构建主机比对路径集
# python3 -c "import json;a=json.load(open('a.json'))['paths'];b=json.load(open('b.json'))['paths'];print('diff',set(a)^set(b))"
PY

echo "== [3] /admin 前缀门判定：真实路由 / 伪造 admin 路由 / 非 admin 伪造路由 =="
for u in "/admin/banner/pages" "/admin/qzv9x_nonexist" "/qzv9x_nonexist"; do
  printf '%-28s -> ' "$u"
  curl -sk -w ' [%{http_code} %{size_download}B]\n' "${BASE}${PFX}${u}"
done

echo "== [4] 阴性对照：同主机已知需鉴权接口 =="
curl -sk -o /dev/null -w '/uc/u/user/infos -> %{http_code} %{size_download}B\n' "${BASE}/uc/u/user/infos"

# 判据：
#  - 两条 /admin/* 返回同长度 CommonResponse(code=-1,msg=ILLEGAL_REQUEST) 且非 admin 伪造路由 404
#      => /admin/ 是前缀级统一过滤器拦截，路由存在但不可达，停止绕过尝试
#  - 只有伪造 admin 路由 404 而真路由正常响应 => 可直接尝试后台接口（注意授权与写入副作用）
#  - [4] 必须 403/401 且 body 极小；若 200 带业务 JSON，说明鉴权整体缺失，结论改写
