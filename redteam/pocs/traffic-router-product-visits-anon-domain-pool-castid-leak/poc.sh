# 流量路由跳转器零鉴权泄露镜像域池与内部路由配置

## 0. 一句话
主体的流量路由域（`flowmetric.life` 一类）把整个跳转器 SPA 挂在 `/api/v1/product-visits` 这个「本应返回 JSON」的路径上，**零账号、零 Cookie、零 Token** 即返回完整 HTML；页面内 `window.ptrck` 明文给出全部内部镜像/兜底域名、castId、地区探测策略与内部接口清单。

## 1. 前置
- 零凭据：不需要任何账号 / Cookie / Token。
- **必须直连**：`curl --noproxy '*'`。走企业/录制代理常见 TLS reset → 假阴性。
- 只读 GET，串行 ≥2s。

## 2. 复现（三发定性）
```bash
H='https://<router-domain>'
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36'

# ① API 路径：本该是 JSON，实际返回跳转器 HTML
curl -sk --noproxy '*' -A "$UA" -H 'Accept: */*' \
  -D hdr_api.txt -o api.html -w '%{http_code} %{size_download} %{content_type}\n' \
  "$H/api/v1/product-visits?cb=$RANDOM"
# 期望 200 + text/html;charset=UTF-8 + 7KB 级

# ② 根路径：同构页面（证明整域就是跳转器，不是误配单一路径）
curl -sk --noproxy '*' -A "$UA" -o root.html -w '%{http_code} %{size_download}\n' "$H/?cb=$RANDOM"

# ③ 直接抠配置块
grep -oE 'window\.ptrck=\{.{0,1200}' api.html | head -1
```
### 命中样貌（原文片段）
```js
window.ptrck={country:"DE",timeoutRequestMs:4000,concurrency:5,
 variant:"ANALYTIC",isAnalyticsEnabled:true,
 castId:"d137060c-6b0c-4dfb-baf6-db2308acbf40",
 domains:{geoDomains:[],
  universalDomains:[
    "https://one-vv1935.com/api/v1/product-visits?castId=d137060c-...",
    "https://one-vv1477.com/...","https://one-vv1902.com/...",
    "https://one-vv1240.com/...","https://one-vv4544.com/..."],
  fallbackDomain:"https://f1w-9347.com/api/v1/product-visits?castId=d137060c-..."},
 swRegistrationTimeout:"2500"};
```

## 3. 判据（三条同时成立）
1. 响应状态 200 且 `content-type: text/html`、体积与跳转器页面同量级（本例 7KB 级）；
2. 正文存在 `window.ptrck` 配置块，且 `domains.universalDomains[]` 非空、带 `castId`；
3. 根路径 `/` 与 API 路径返回**同构**页面（排除「单一路径误配」的解释）。
并核对响应头指纹：`server: cloudflare` + `via: 1.1 Caddy` + `x-envoy-upstream-service-time` ⇒ 典型 Cloudflare → Caddy → Envoy 跳转器栈。

## 4. 拿到的信息怎么用
- `universalDomains[]` + `fallbackDomain` = **绕开主域地区硬封（hard_block）的旁域入口清单**，可直接在镜像域上访问业务面/登录页；
- `castId` + 探针协议（`/1.txt?v=<ts>`，内容需等于特定标记）+ `swRegistrationTimeout` 泄露 ⇒ 可复刻域名选择逻辑，用于选择劫持/投毒或伪造分析上报；
- `/api/v1/domains/analytics`、`/api/v1/redirect/analytics` 由 `sendBeacon` 无凭据上报 ⇒ 未鉴权可写面，可用于污染跳转分析数据。

## 5. 失败原因对照
| 现象 | 原因 |
|---|---|
| TLS reset / 000 | 走了代理，改 `--noproxy '*'` |
| 200 但是 JSON / 404 | 该跳转器改版，路径已换；换回 `/` 或从主站首页 `window.INITIAL_DATA` 里找 `routerDomain` 再取 |
| 200 但无 `window.ptrck` | 命中 CDN 缓存的错误页或挑战页；带随机 `cb=` 破缓存重试 |
| 页面同构但 `universalDomains` 为空 | 该出口国家命中 `geoDomains` 分支；换出口再看 |

## 6. 未证明的部分（如实标注，别当结论用）
- 未验证跳转目标是否可被请求参数控制（是否构成开放重定向）；
- `/1.txt` 探针与两个 analytics 接口的参数注入/任意写未实测——只从页面逻辑读出「无凭据可写」这一结构事实；
- 该配置是「主动泄露」而非「越权提权」：拿到的是域池与路由情报，本身不给业务数据。

## 7. 定级与修复
- medium：泄露内部镜像域池与路由配置，直接削弱主域地区封禁效果，并给出横向测绘同主体基础设施的入口清单；但未直接取得业务数据。
- 修复：`/api/v1/product-visits` 应是服务端接口并做鉴权/来源校验，不要把带镜像域池的运行时配置下发到匿名页面；域池改为服务端选择；analytics 上报加签名与来源校验。