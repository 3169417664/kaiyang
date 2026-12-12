# Safe Config /cfg/api/v1/safe-apps/ 缓存键不含查询串（CloudFront）

## 结论
CloudFront 分发对该路径「转发查询串，但缓存键不含查询串」：同一路径下任意查询串都命中同一条缓存对象。
后果：
- 该 API 的 `chainId` / `clientUrl` / `url` / `onlyListed` 筛选参数对匿名（无 Cookie，走边缘缓存）客户端**完全失效**；
- 匿名客户端会拿到与其查询条件相矛盾的数据；
- `cache-control: max-age=600`，该路径的共享缓存体在 600 秒 TTL 内由窗口内**第一个到达源站**的请求决定（谁能抢到过期后的首个请求即可决定其他匿名用户 10 分钟内看到的内容——此竞态污染为**推断，未实测**）。

影响面：该服务只承载公开链配置与 safe-app 目录，不含用户/交易/资金数据 → 低危。
`/cfg/api/v1/chains/` 与 `/chains/{id}/` 未被缓存、不受影响。

## 前置条件
- 目标 host 形如 `safe.<域名>`，路径 `/cfg/api/v1/safe-apps/`（Safe Config Service，Django）。
- 响应带 `x-cache` / `age` / `cache-control: max-age=600` / `vary: Cookie,origin`。
- 直连边缘，不走本机/平台 HTTP 代理：`curl --noproxy '*'`；多边缘 IP 需逐个验（缓存不共享）。

## 复现步骤（三步，缺一不成定论）

### A. 从未出现过的随机查询串 → 首次即命中旧条目
```http
GET /cfg/api/v1/safe-apps/?chainId=0&cachebust=1794335355774862015 HTTP/1.1
Host: safe.eni.top
User-Agent: $ARTEX_UA
（不带 Cookie）
```
```http
HTTP/2 200
content-length: 434
x-cache: Hit from cloudfront
age: 261
cache-control: max-age=600
vary: Cookie,origin

[{"id":1,"url":"https://safe.eni.top/tx-builder/","name":"Transaction Builder","chainIds":[173], ...}]
```
判据：一个从未被请求过的随机 query 直接 `Hit`，且 `age: 261` 说明条目早已存在 ⇒ 查询串不参与缓存键。

### B. 带唯一 Cookie 强制回源 → 源站过滤正常
```http
GET /cfg/api/v1/safe-apps/?chainId=0 HTTP/1.1
Host: safe.eni.top
User-Agent: $ARTEX_UA
Cookie: probe=<随机唯一值>
```
```http
HTTP/2 200
content-length: 2
x-cache: Miss from cloudfront

[]
```
判据：回源后按 `chainId=0` 返回空列表，证明过滤逻辑存在、缺陷在 CDN 缓存键而不在业务代码。

### C. 匿名带筛选参数 → 拿到与条件矛盾的数据
```http
GET /cfg/api/v1/safe-apps/?chainId=0 HTTP/1.1
Host: safe.eni.top
User-Agent: $ARTEX_UA
（不带 Cookie）
```
```http
HTTP/2 200
content-length: 434
x-cache: Hit from cloudfront
age: 265

[{"id":1,...,"chainIds":[173]}]
```
判据：匿名客户端请求 `chainId=0` 却拿到 `chainIds=[173]` 的完整列表。

### 对照（证明只影响该路径）
```http
GET /cfg/api/v1/chains/?ordering=(SELECT 1)&limit=99999999999999999999
```
连发多次均 `x-cache: Miss`、响应无 `cache-control` ⇒ `/chains/` 不走该缓存策略。

## 常见失败原因
- **单发一次 HIT 不能定论**：必须先用随机 query 证明该 URL/query 从未被请求过，且 `age > 0`。
- 带 Cookie 的请求因 `Vary: Cookie` 永远 Miss，观察共享缓存必须**不带 Cookie**。
- 两次请求间隔跨过 TTL（600s）会回源导致全是 Miss，应连续快速复测。
- 不同边缘节点缓存独立，需固定/逐个验证。
- 本机代理可能按 Host 分流或 TLS 重置，出现假 403/空包时加 `--noproxy '*'`。

## 修复要点
在 CloudFront 缓存策略中把查询串纳入缓存键（或对该路径禁用缓存），并确认 `Vary` 与业务筛选参数一致。
