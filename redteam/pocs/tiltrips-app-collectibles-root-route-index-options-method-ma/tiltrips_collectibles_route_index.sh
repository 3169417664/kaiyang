# app.tiltrips.com /api/v1/collectibles/ 根路由索引 + OPTIONS 方法矩阵
# 结论：mTLS 客户端证书 = 唯一门槛；持证即匿名（无 Cookie/无 Authorization）读全量路由字典

## 0. 前置
#   client.crt / client.key —— app.tiltrips.com 的 mTLS 客户端证书
#   （来源：APK 解包内嵌；本环境历史任务 i17499 落盘）
#   EDGE_IP —— 当前解析到的 Cloudflare 边缘（本例 104.20.45.234）
#   本机有系统代理：所有 curl 必须 --noproxy '*'，并用 --resolve 锁 IP

## 1. 对照组（无证书）—— 用于证明“证书是前提”
curl -sS --noproxy '*' -o /dev/null -w 'no-cert: %{http_code}\n' \
  "https://app.tiltrips.com/api/v1/collectibles/"
# 期望：no-cert: 403 ；响应体为 Cloudflare "Attention Required"

## 2. 主判据（有证书，无身份）
curl -sS --noproxy '*' --resolve app.tiltrips.com:443:104.20.45.234 \
  --cert client.crt --key client.key \
  -w '\nHTTP %{http_code} %{size_download}B\n' \
  "https://app.tiltrips.com/api/v1/collectibles/"

# 实测回显（2026-11-08）：
# HTTP/2 200 , 1383B
# {
#   "packs":        "https://app.tiltrips.com/api/v1/collectibles/packs/",
#   ... (共 19 条子路由) ...
#   "scans":        "https://app.tiltrips.com/api/v1/collectibles/scans/"
# }
# 子路由清单覆盖 packs 与 scans 两端，属 DRF DefaultRouter 的 api-root 视图

## 3. OPTIONS 方法矩阵
curl -sS --noproxy '*' --resolve app.tiltrips.com:443:104.20.45.234 \
  --cert client.crt --key client.key \
  -X OPTIONS -o /dev/null -D - \
  "https://app.tiltrips.com/api/v1/collectibles/scans/"
# 实测回显：HTTP 200 , Allow: POST, OPTIONS

# 批量枚举：
for p in packs scans portfolio/alerts marketplace/listings marketplace/offers \
         shipments group-rips showcases speculations dashboards; do
  printf '%-24s ' "$p"
  curl -sS --noproxy '*' --resolve app.tiltrips.com:443:104.20.45.234 \
    --cert client.crt --key client.key -X OPTIONS -o /dev/null -D - \
    "https://app.tiltrips.com/api/v1/collectibles/$p/" | grep -i '^allow:' 
done
# 实测：9 个端点支持 POST（portfolio/alerts、marketplace/listings、marketplace/offers、
#       shipments、group-rips、showcases、speculations、dashboards、scans）
# 其余为 GET/HEAD 只读族

## 4. 判据
#   200 + JSON 绝对 URL 字典  → 根索引未做身份校验，mTLS 后即为匿名可读
#   Allow 含 POST             → 该资源存在写面，进入业务越权/参数审计
#   去掉证书 403              → 确认门槛是 mTLS 而非“公开 API”

## 5. 失败排查
#   代理污染：curl 加 --noproxy '*'；返回 502 或 9B 空体基本都是代理页
#   边缘不一致：--resolve 固定 IP
#   证书不匹配：openssl x509 -noout -modulus -in client.crt | md5sum
#                openssl rsa  -noout -modulus -in client.key | md5sum   # 两者须一致
#   尾斜杠：DRF 缺尾斜杠会 307 Redirect，跳转后需重放证书
#   Cloudflare 403：先做无证书对照，别把 CDN 的 403 当成路由不存在

## 6. 来源说明
#   本路径新取得：1383B 根索引 + OPTIONS 头（tasks/61/i17628/）
#   另一份 492KB / 414 条 /api/v1/ 全量 OpenAPI 来自任务 i15000 落盘，
#   非本路径产出，引用时须标注来源，勿混为本次证据
