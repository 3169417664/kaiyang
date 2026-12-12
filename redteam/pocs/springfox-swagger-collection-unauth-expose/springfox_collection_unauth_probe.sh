#!/usr/bin/env bash
# Springfox(Swagger 2.0) /collection 后端 —— 文档 + 调试接口 + 业务接口 未鉴权取证
# 用法: bash springfox_collection_unauth_probe.sh https://<host> [前缀，默认 /collection]
# 前置: 公网可达；无需账号/token/Cookie；本机有代理时必须 --noproxy '*'。
# 纪律: 只做只读探测；写类接口（upload/deploy/withdraw/claim）只登记清单，不发请求。

set -u
HOST="${1:-https://forge.ai-smart.io}"
PFX="${2:-/collection}"
CURL="curl -sS --noproxy '*' --max-time 25"
UA="${ARTEX_UA:-Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/120 Safari/537.36}"
H=(-H "User-Agent: $UA" -H "Accept: */*")

echo "== 0) 基线：确认 /collection 是该后端而不是 SPA 兜底 =="
# SPA 兜底的特征：任意路径都 200 + 同一份 HTML 外壳（几百字节~几十KB text/html）。
# 真后端特征：/v2/api-docs 返回 application/json 且首字符是 '{'。
$CURL "${H[@]}" -o ./baseline_root.html -w 'GET %{url_effective} -> %{http_code} %{content_type} %{size_download}B\n' "$HOST$PFX/" || true

echo
echo "== 1) Swagger 2.0 规范（核心判据）=="
$CURL "${H[@]}" -o ./api-docs.json \
  -w 'GET %{url_effective} -> %{http_code} %{content_type} %{size_download}B\n' "$HOST$PFX/v2/api-docs" || true
head -c 200 ./api-docs.json 2>/dev/null; echo

echo
echo "== 2) 解析规范：鉴权声明 / path 数 / controller 分布 =="
python3 - <<'PY' 2>/dev/null || echo "[!] 解析失败：响应不是 JSON（大概率命中了 SPA 兜底或 404 页面）"
import json, re, collections, sys
try:
    d = json.load(open('./api-docs.json', encoding='utf-8'))
except Exception as e:
    print("[!] not json:", e); sys.exit(1)
print("swagger   :", d.get('swagger'))
print("info      :", (d.get('info') or {}).get('title'), (d.get('info') or {}).get('version'))
print("host      :", d.get('host'), " basePath:", d.get('basePath'))
print("securityDefinitions:", d.get('securityDefinitions'))
print("security           :", d.get('security'))
paths = d.get('paths') or {}
print("paths     :", len(paths))
tags = collections.Counter()
for p, ops in paths.items():
    for m, op in (ops or {}).items():
        for t in (op or {}).get('tags') or ['<no-tag>']:
            tags[t] += 1
print("controllers:", len(tags))
for t, n in tags.most_common():
    print("   %-40s %d ops" % (t, n))
sens = [p for p in paths if re.search(r'(upload|deploy|withdraw|claim|deposit|admin|file)', p, re.I)]
print("\n[敏感/写类 path —— 只登记，不请求]")
for p in sorted(sens): print("   ", p)
PY

echo
echo "== 3) swagger-resources 交叉确认（Springfox 特征端点）=="
for p in "$PFX/swagger-resources" "$PFX/swagger-resources/configuration/ui" "$PFX/swagger-resources/configuration/security"; do
  $CURL "${H[@]}" -o /dev/null -w "GET $p -> %{http_code} %{size_download}B\n" "$HOST$p" || true
done

echo
echo "== 4) 调试 controller：无凭证是否可执行并回显 =="
for p in "$PFX/mar/test/test" "$PFX/test/test"; do
  echo "--- $p"
  $CURL "${H[@]}" -i "$HOST$p" | head -c 600; echo
done

echo
echo "== 5) 只读业务接口：无凭证是否返回数据 =="
for p in "$PFX/mar/models/list" "$PFX/mar/nft/list" "$PFX/mar/wallet/balance"; do
  $CURL "${H[@]}" -o ./out.bin -w "GET $p -> %{http_code} %{size_download}B  " "$HOST$p" || true
  head -c 160 ./out.bin 2>/dev/null; echo
done

echo
echo "== 6) 鉴权缺位的判据：敏感接口返回「参数校验」而不是 401/403 =="
$CURL "${H[@]}" -i "$HOST$PFX/mar/deposit/record/list" | head -c 400; echo

cat <<'EOF'

================= 判据与常见失败原因 =================

【成立】同时满足 1+2+3：
 1) /<pfx>/v2/api-docs 返回 200 且 Content-Type=application/json、body 以 {"swagger":"2.0" 开头；
 2) 规范里 securityDefinitions 与顶层 security 均为 null/缺失 —— 说明作者压根没在文档层声明鉴权方案；
 3) 至少一个业务/调试端点无任何认证头返回 200 + 业务数据，或返回 500/参数校验错误
    而不是 401/403。注意：只有 401/403 才说明鉴权在位；code=500 "xxx cannot be empty"
    意味着请求已进入业务方法体，鉴权层不在。

【不成立 / 易误判】
 - 任意路径都 200 且 body 是同一份 HTML（十几KB、<!DOCTYPE html>）→ SPA 兜底，未暴露任何接口；
   必须比对 size 与 content-type，不要用「200 即存在」。
 - /v2/api-docs 返回 404/403，但 /swagger-ui.html 302 → 文档可能被网关按路径拦，换前缀再试
   （如 /api/v2/api-docs、/<svc>/v2/api-docs），或从 swagger-resources 反查真实 group。
 - Springfox 版本差异：2.x 默认 /v2/api-docs + /swagger-resources；3.x 改 /v3/api-docs，
   两者都试，路径命中哪个以实际返回为准。
 - 403/空包但同段其他 host 正常 → 本地代理改源 IP 被 WAF 拦，加 --noproxy '*' 或换出口重测。
 - 规范里 host/basePath 与探测域名不一致 → 后端位于网关后，真实入口可能是 host+basePath，
   直接用 basePath 拼请求。
 - 只读 200 但 body 是 {"code":401,"message":"未登录"} 这类 HTTP 200 包装体 → 鉴权在位，
   判 HTTP 状态码会误判，必须读 body。

【下一步（在「未鉴权」成立之后）】
 a) 从 paths 里挑只读 GET（list/detail/info/query）逐个零凭证验证是否返回真实数据；
 b) 对返回数据的接口再做水平越权（替换 id/address/uid 为他人值）；
 c) 调试类 controller（test/*、demo/*、sys/*）尝试只读方法，确认能否进一步落地；
 d) 写类接口（upload/deploy/withdraw/claim）默认不碰 —— 真要验证用不存在 id / 幂等同值。

【本条目实测样本（2026-11-10，task#195）】
 GET /collection/v2/api-docs      -> 200 42679B, 50 paths / 26 controllers, securityDefinitions=null, security=null
 GET /collection/mar/test/test    -> 200 {"success":true,"message":"success","code":200,"result":"测试一222下"}
 GET /collection/mar/models/list  -> 200 9817B 业务模型数据
 GET /collection/mar/deposit/record/list -> 200 {"success":false,"message":"Address cannot be empty !","code":500}
     ↑ 参数校验先于鉴权 = 鉴权层缺失（该接口能否真正取到他人流水，是本条未验证的部分）
EOF
