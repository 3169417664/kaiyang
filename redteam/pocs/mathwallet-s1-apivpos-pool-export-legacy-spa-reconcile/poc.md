# s1.mathwallet.org 匿名 apiVpos 池数据导出 × 旧 cloud SPA 渲染值对账

## 0. 一句话
`s1.mathwallet.org` 的 PHP 后端信任客户端头 `X-Rewrite-URL`。对 `/index.php?<query>` 附加
`X-Rewrite-URL: /apiVpos/getVposList`（或 `/apiVpos/getVpos`）即可**无会话**读取 VPOS 质押池记录。
本条重点不是接口本身，而是**如何把匿名导出定性为「生产真实数据」**：在旧 cloud SPA 源站上渲染同一份数据，
做「DOM 数值逐字对账 + 响应体 SHA256 字节对账 + 渲染隔离对账」三件套。

## 1. 前置条件
- `s1.mathwallet.org` 可按主机名 CONNECT 访问（HTTPS:443）；无需账号 / Cookie / Token / 签名。
  响应只下发匿名 `PHPSESSID`，不是凭证。
- 旧 cloud SPA 仍挂在源站：公网 `cloud.mathwallet.org` 已被 CloudFront 换成停服静态页，
  必须保持 `SNI = cloud.mathwallet.org`、连接打到源站 `47.243.103.241:443`。
- 能运行 headless Chrome + CDP（取 DOM 与 XHR 响应体）；浏览器侧建议本地 allowlist 代理，
  只放行 `cloud.mathwallet.org`，其余 CONNECT 全部 DENY。

## 2. 匿名导出（s1，两条请求）

```bash
# 池列表
curl -sS -D - 'https://s1.mathwallet.org/index.php?lang=en&v=1.0' \
  -H 'X-Rewrite-URL: /apiVpos/getVposList'

# 单池详情（ID=10 → MATH Pool；ID=23 → MATH(BEP20) Pool）
curl -sS -D - 'https://s1.mathwallet.org/index.php?lang=en&v=1.0&ID=10' \
  -H 'X-Rewrite-URL: /apiVpos/getVpos'
```

实测回显（200）：

```json
{"success":true,"data":{"vposData":[
  {"ID":"10","name":"MATH Pool","annual":"10.14%","totalBalance":"51133878.6103"},
  {"ID":"23","name":"MATH(BEP20) Pool","annual":"10.14%","totalBalance":"48171.7889"}
], "..."}}
```
`getVposList` 约 730B，`getVpos?ID=10` 约 1039B。

对照（证明头是变量、路径形态不行）：
- 不带 `X-Rewrite-URL` → 93B `{"success":false,"data":{"errCode":0},"message":"您的请求无效。"}`
- 用 `/index.php/apiVpos/getVpos?id=10` 路径形态 → 302 到 `https://www.mathwallet.org`（约 145B 默认页）

> 完整的 X-Rewrite-URL 机制、93B/302 判据、以及 transactions/getTransaction/getPool 三个导出动作见知识库 id=856。

## 3. 旧 cloud SPA 渲染（源站直连）

```bash
# 保持 Host/SNI，把域名解析改到源站
curl -sS --connect-to cloud.mathwallet.org:443:47.243.103.241:443 \
  -D - -o /dev/null 'https://cloud.mathwallet.org/'
# 判据：200 + nginx/1.20.1 + 旧 SPA 外壳（不是 CloudFront 停服页）
```

浏览器（headless Chrome + CDP，本地 allowlist 代理仅放行 cloud.mathwallet.org）：

1. 打开 `https://cloud.mathwallet.org/#/mining`（hash 路由，不新增页面加载），等 XHR 完成；
2. 取 `document.querySelectorAll('.vpos-card')` 的 DOM 文本；
3. 取页面自身同源 XHR `GET /api/apiVpos/getVposList?v=1.0&lang=en` 的响应体并算 SHA256；
4. 同文档内 `location.hash = '#/mining/detail/10'`，再取 DOM 文本 +
   XHR `GET /api/apiVpos/getVpos?v=1.0&ID=10` 的响应体 SHA256。

实测 DOM：

```
.vpos-card[0] = MATH Pool | Est. APR 10.14% | Total (MATH) 51,133,878.6103
.vpos-card[1] = MATH(BEP20) Pool | Est. APR 10.14% | Total (MATH_BEP20) 48,171.7889

#/mining/detail/10:
MATH Pool / Est. APR 10.14% / 1000 Mining Power /
Generate Profits 2026-11-11 / Distribute Profits 2026-11-12 /
Stake at least 5 MATH / Unstaked assets will be locked for 21 days /
Start to profit the next day / Profits settled at 04:00 (GMT) each day /
Profits will be sent to the Cloud wallet, which could be withdrawn at any time.
```

## 4. 判据（三条全中才写「生产数据实锤」）

1. **数值对账**：DOM 里的 `51,133,878.6103` / `48,171.7889` / `10.14%` 去千分位后，
   与 s1 匿名字段的 `totalBalance` / `annual` **逐字符相同**；详情页 name/APR/收益日/规则与 `getVpos` 字段逐字相同。
2. **字节对账**：页面同源 XHR 的响应体 SHA256 与 s1 匿名导出响应体 SHA256 **相同**
   （`getVposList` 两侧同为 730B；`getVpos` 两侧同为 1039B，
   getVpos 侧 sha256 = `ef491e72…fc017b`）。相同 ⇒ 同一后端、同一份数据，排除测试/缓存值。
3. **隔离对账**：浏览器侧代理日志中域外 CONNECT 全部 DENY（google/gstatic/alicdn/captcha 等），
   仅 ALLOW `cloud.mathwallet.org`；未借用任何他人会话（自控会话均已过期且未使用）。

## 5. 边界（不要过度定级）
- 前端只渲染**池级聚合**：池名、年化、总余额、规则文本。
  逐笔 stake 明细（txHash / 地址 / 金额 / 时间，实测 `total=8,348,592`）**不会**出现在 DOM 里，
  别写「页面能看到逐笔交易」。
- 池总余额是聚合值，不构成资金操作能力；报告里按数据面写，不要吹成可改余额/提现。

## 6. 失败时的常见原因

| 现象 | 原因 | 处理 |
|---|---|---|
| 拿到 CloudFront 停服公告页 | 没直连源站或没保持 SNI/Host | `curl --connect-to cloud.mathwallet.org:443:47.243.103.241:443`，或 raw CONNECT + TLS SNI |
| 池页空白 / 回 8005 | 私有接口（`*apiVpos/mine*` 等）鉴权失败 | 用 CDP `Network.setBlockedURLs` 只拦私有请求，公开池数据来自未修改的 200 响应 |
| DOM 数值与导出对不上 | 两次取样时间窗不同（池余额随质押变化）或页面读缓存 | 同一时间窗内重取，两边同时抓 |
| 判成前端页不敢下结论 | PHP 后端统一回 `Content-Type: text/html` | 看 `Content-Length` 与 body 的 `success` 字段 |
| 拿到代理页 / TLS 重置 | 本机 HTTP 代理改包 | 先 `--noproxy '*'` 对照，或显式走平台代理并核对出口 |
| 「您的请求无效。」93B | `X-Rewrite-URL` 没带上 / 被中间层删除 | `-D -` 确认请求头；换 `/apiTwitter/login` 入口再试 |

## 7. 关联条目
- id=856：同后端同机制的全量导出面（`transactions` / `getTransaction` / `getPool`，834 万条质押交易）。
- id=752：cloud 源站 SNI 直连（CloudFront 停服后用 `--connect-to` 打源站）与上传策略面。
- id=849 / id=860：s1 `apiApp/dangerUrlFilter` 反射页与 `Domain=.mathwallet.org` 的 PHPSESSID 会话固定。