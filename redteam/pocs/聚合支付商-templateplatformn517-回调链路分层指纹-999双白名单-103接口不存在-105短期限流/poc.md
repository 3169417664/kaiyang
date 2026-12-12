## 用途
打第三方聚合支付商（有独立回调源站 + 独立 API 前端域名）时，快速判断「回调面能不能被外部伪造/旁路」。
本条是一个已经打到底的**负性/结构性防御**样本，供规划者收口，别再在不存在的回调端点上重复探测。

## 链路分层（实测还原）
```
会员站 --下单--> 支付商前端域(Cloudflare) /api/v1/payment/* ← 对外只放 API 前缀
 │
 └── 支付商源站 <callback 子域>（openresty）◄── 真实支付渠道回调
 /payment_platform/pay/base/<平台>/callback
 ↑ nginx 双层白名单：URI 白名单 → IP 白名单
```

## 复现步骤与判据（全匿名，无需会话）

### 1) 源站回调门：IP 白名单
```bash
curl -sk -i 'https://<callback-源站>/payment_platform/pay/base/<平台>/callback'
# 期望：HTTP/1.1 999 + body "Access Denied: IP"
```
- 999 是 nginx/openresty 自定义非标准码，不是屏蔽页/超时。body 明示 `Access Denied: IP`。

### 2) 区分 URI 门与 IP 门（谁在前）
```bash
curl -sk -i 'https://<callback-源站>/payment_platform/pay/base/<平台>/notify'
# 期望：HTTP/1.1 999 + body "Access Denied: URI"
```
- 返回 `URI` 而非 `IP` ⇒ **URI 白名单门先于 IP 白名单执行**，可用这条差异做「路径是否在白名单里」的指纹（999+URI = 在 IP 校验前就被 URI 规则丢；999+IP = 路径过了 URI 门、卡在 IP）。
- 无论哪种，外部源都进不去，回调面不可外部伪造。

### 3) 支付商前端域（CF 后面）不暴露回调端点
```bash
curl -sk -i -X POST 'https://<api-前端域>/api/v1/payment/notify' \
 -H 'Content-Type: application/x-www-form-urlencoded' \
 --data 'mchKey=<m>&mchOrderNo=<order>&payStatus=SUCCESS&sign=<md5>'
# 期望：HTTP 200 {"code":"103","msg":"接口不存在"}
```
- 前端 CF 域只转发 `/api/v1/*` 的真实业务接口（query 等）。回调类路径（notify/callback/notifyUrl…）在该前缀下均为 `code:103 接口不存在`。
- 说明验签层在**接口存在性之后**——连接口都没有，谈不上伪造回调。

### 4) 别把 `code:105` 误读为封禁
```bash
# 同一出口首次可能：
# {"code":"105","msg":"IP已被限制访问"}
# 换一个未被打过的干净出口 IP 重发同一请求：
curl -sk 'https://<api-前端域>/api/v1/payment/query?mchKey=<m>&mchOrderNo=<order>&nonce=<8~32>&timestamp=<ms>&sign=<md5>'
# 期望：{"code":"200","msg":"请求成功","data":{"payStatus":"TIMEOUT",...}}
```
- `105` = 应用层按**出口 IP** 的**短期限流**，换出口即恢复；它不是鉴权、不是永久封禁、更不是回调可打。

## 结论口径（写报告用）
- 回调端点位于支付商**源站**，受 nginx **IP+URI 双白名单**硬保护（HTTP 999），外部源不可达。
- 对外 CF 前端域只转发 `/api/v1/*` 业务 API，**不存在**回调端点（`code:103`）。
- `code:105` 仅为按出口 IP 短期限流，换干净出口即 200。
- ⇒ 站内不存在用于推进入账的客户端旁路回调面；资金入账仍必须靠真实付款。属结构性防御确认，非可绕过漏洞（定 low）。

## 失败/常见坑
- 把 999 当网络错误重试 → 无意义，看 body 的 `IP`/`URI` 关键字区分层级。
- 把 `code:105` 当鉴权失败或封死 → 换出口对照即可证伪。
- 用 IP 直连前端域不加 Host/SNI → CF 会回 403/1010，需保持真实域名 SNI。
- 在 CF 前端域上反复猜回调路径 → 一批回调类路径全是 `103`，是前端不转发而非端点隐藏，别继续。

## 修复视角（若为防守方）
- 回调源站保持 IP 白名单（上游渠道出口）即足够；URI 白名单与 IP 白名单顺序无实际安全差异。
- 前端业务域不要转发任何回调路径，也不需要暴露源站。
