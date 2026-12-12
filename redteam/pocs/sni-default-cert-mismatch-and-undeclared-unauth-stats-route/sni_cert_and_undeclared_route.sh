# yongli88.co 系：SNI 默认证书回落 + slot 反代实例未声明免鉴权路由 /api/v1/stats
# 全部命令均为只读，interval 可控；命令中域名/IP 换成同类目标的对应值即可复用

## 一、证书 SNI 矩阵（判断子域是否配了专属 server block / 证书）

for h in www.yongli88.co yongli88.co admin.yongli88.co kefu.yongli88.co; do
  echo "=== SNI=$h @47.243.254.11"
  echo | openssl s_client -connect 47.243.254.11:443 -servername "$h" -tls1_2 2>/dev/null \
    | openssl x509 -noout -subject -ext subjectAltName -issuer -enddate
done

echo "=== SNI=slot.yongli88.co @47.243.225.16"
echo | openssl s_client -connect 47.243.225.16:443 -servername slot.yongli88.co -tls1_2 2>/dev/null \
  | openssl x509 -noout -subject -ext subjectAltName -issuer -enddate

# 实测输出（2026-11-11）：
#  SNI=www.yongli88.co   → subject=CN=09.yl8.io
#                          SAN: DNS:09.yl8.io            （不含 www.yongli88.co）
#                          LE YR2, notAfter Nov 27 2026
#  SNI=slot.yongli88.co  → subject=CN=ft-c.cn-api-shorebird.click
#                          SAN: DNS:ft-c.cn-api-shorebird.click （不含 slot.yongli88.co）
#                          LE YR1, notAfter Jan 12 2027
#  SNI=kefu.yongli88.co  → subject=CN=kefu.yl8.io
#                          SAN: DNS:kefu.hyw666.cc, DNS:kefu.yl8.io, DNS:kefu.yongli88.co
#  对照（正常）：
#  SNI=yongli88.co       → subject=CN=yongli88.co / SAN=DNS:yongli88.co
#  SNI=admin.yongli88.co → subject=CN=admin.yongli88.co
#
# 判据：
#  1) Subject CN 与 SAN 都不包含请求的 SNI 主机名 → 该名字没有专属证书，
#     请求落到了 nginx 的 default_server（未配 server_name 的兜底块）。
#  2) SAN 里出现同主体的其它品牌域名 → 品牌簇关联线索（本例 kefu 一张证书同时覆盖
#     yl8.io / hyw666.cc / yongli88.co 三个品牌）。
#  3) 严格校验的客户端（浏览器/curl 默认）必然 TLS 失败，属于可用性缺陷 + 信息泄露；
#     不要据此推断"证书可被绕过解密"，那需要私钥。

## 二、slot 实例：spec 内/外的路由对比

T=https://slot.yongli88.co
IP=47.243.225.16

# 1) 取 OpenAPI spec（388302B / 70 路径）
curl -sS --noproxy '*' -k --resolve slot.yongli88.co:443:47.243.225.16 \
  -o spec.json -w 'spec: %{http_code} %{size_download}\n' "$T/openapi.json"

# 2) 目标路径是否在 spec 内（本例 0 命中 ⇒ 未声明）
grep -c 'stats' spec.json

# 3) 无凭据打该路径
curl -sS --noproxy '*' -k --resolve slot.yongli88.co:443:47.243.225.16 -D- "$T/api/v1/stats"
# HTTP/2 200
# content-type: application/json
# access-control-allow-origin: *
# cache-control: public, max-age=300
# {"patch_installs":{"value":817854441,"per_second":43.643796296296294,
#                    "as_of":"2026-11-11T15:00:00.000Z"}}

# 4) 证明没有鉴权中间件（不是"碰巧放行"）
curl -sS --noproxy '*' -k --resolve slot.yongli88.co:443:47.243.225.16 \
  -H 'Authorization: Bearer invalidtoken123' "$T/api/v1/stats"
# 同样 200，正文一致

# 5) 阴性对照（必做）
for p in /api/v1/auth /api/v1/zzq-nonexistent-17665-18389 /m/ /admin/ /metrics /debug/pprof /api/v1/healthz; do
  curl -sS --noproxy '*' -k --resolve slot.yongli88.co:443:47.243.225.16 \
    -o /dev/null -w "$p -> %{http_code} %{size_download}\n" "$T$p"
done
# 实测：全部 401 / 160B
# {"code":"user_unauthorized","message":"...","data":null}
# 92 条未声明路径同一结果 ⇒ 不是兜底 200，而是真实注册的免鉴权路由

# 6) 参数扰动（看数据面能否扩大）
for q in '?app_id=1' '?days=7' '?format=json' '?limit=1'; do
  curl -sS --noproxy '*' -k --resolve slot.yongli88.co:443:47.243.225.16 \
    -o /dev/null -w "$q -> %{http_code} %{size_download}\n" "$T/api/v1/stats$q"
done
# 实测：恒为 200 / 105B，数值不变 ⇒ 仅聚合指标，不扩大

## 三、结论模板
- 证书层：<子域> 无专属证书，SNI 回落默认证书 CN=<x>（SAN 不含请求名）；
  附带泄露同主体品牌域 <a,b,c> → 品牌簇关联。
- 应用层：<host>/<path> 未在自身 openapi.json 声明（grep 0 命中），无 Authorization
  返回 200 + 真实聚合数值，无效 token 同结果，随机路径 401 ⇒ 真实免鉴权路由。
  响应头 CORS: * + cache-control: public ⇒ 任意第三方站点可跨域静默读取。
- 定级：仅运营规模指标（全局聚合、非白标凭据/用户数据）→ low；
  若同法找到带 app_id/tenant 入参的只读路由，可升 medium/high。
