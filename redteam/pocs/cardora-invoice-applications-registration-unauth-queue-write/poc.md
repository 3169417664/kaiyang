# POST /api/invoice-applications/registration 零凭据写入发票申请队列（业务写接口漏挂鉴权中间件）

## 适用前提
- 目标为「SPA 前台 + Spring Boot JSON API」的自研代充 / 虚拟商品平台，且存在两类路由树：
  前台业务 `/api/<resource>` 与后台管理 `/api/admin/**`。
- 零账号 / 零 Cookie / 零 Authorization / 零 Token。
- 一个真实在售 `productId`：`GET /api/products` 里 `status=ON_SALE` 的 id（本例 679244480905216 = Chat GPT Go）。
- 通道：目标 host 按源 IP 分流，直连常被前置 nginx 以 548B 页面拦截；需换可用出口代理并发 `--http1.1`（否则第一发就 548B 假阴性）。

## body 契约（离线从后台 SPA chunk 还原，0 请求）
后台发票管理页 `AdminInvoicesView-<hash>.js` 的表单提交 → `invoice-<hash>.js` 中
`n.post("/invoice-applications/registration")`，模型字段：
`{productId, orderNo, invoiceAmount, titleType, invoiceTitle, taxNumber, recipientEmail, invoiceRemark}`
（实测额外带 `contact` 也被接受。）

## 请求 1：零凭据首次写入
```http
POST /api/invoice-applications/registration HTTP/1.1
Host: <api-host>
User-Agent: Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36
Content-Type: application/json
Origin: https://<api-host>
Referer: https://<api-host>/

{"productId":"<ON_SALE_PRODUCT_ID>","orderNo":"","invoiceAmount":0.01,"titleType":"PERSONAL","invoiceTitle":"PROBE-TITLE","recipientEmail":"probe@example.invalid","invoiceRemark":"probe","contact":"probe"}
```
实测响应（102B）：
```json
{"code":0,"message":"success","data":{"id":1295,"status":"PENDING","createdAt":"2026-11-13T01:57:42"}}
```
响应头特征：`Server: nginx/1.26.2`、`Content-Type: application/json`、`Cache-Control: no-store`、
`Access-Control-Allow-Origin: https://<api-host>`。

判据：HTTP 200 且业务 `code=0`，且 data 中回吐 **自增主键 id + 状态机初值 PENDING + 服务端时间戳**。
这三个字段只有真正落库后才可能回吐（前端也是拿到成功体后才刷新列表并弹「开票申请已新增」）。

## 请求 2：落库 oracle（同一 body 重复提交）
间隔 ≥7s 再发一次完全相同的 body：
```json
{"code":0,"message":"success","data":{"id":1296,"status":"PENDING","createdAt":"2026-11-13T01:58:05"}}
```
判据（缺一不可）：
1. 主键严格单调 +1（1295 → 1296）——若是「只回成功码不落库」的假成功，两次必回同一 id 或空 id。
2. `createdAt` 是新的服务端时间戳（本例相差 23s），不是请求回显。
3. 响应中无任何「重复 / 已提交 / 请勿重复」文案 —— 服务端既无幂等键也无同主体频率限制，
   该队列可被零凭据无上限刷入。
4. `id=1295` 说明写入前该表已有 1294 条真实业务记录，本探针两条为纯自造数据。

## 阴性对照（证明不是全站无鉴权）
```http
POST /api/admin/invoices/list HTTP/1.1
Content-Type: application/json

{}
```
→ `401 / ~70B {"code":401,"message":"登录已过期，请重新登录","data":null}`。
同 host `/api/admin/**` 是 catch-all 拦截，而本接口挂在无 admin 前缀的 `/api/invoice-applications*` 上，
零凭据直接拿到 200 + 业务成功体 —— 明确分叉，属该组前台接口自身漏挂鉴权。

## 常见失败原因
- **直连得到 548B nginx 拦截页**：是出口被前置层按源 IP 拦，不是漏洞不存在。换出口代理 + `--http1.1` 重试；
  同理，走会改写响应的中间代理容易得到假阴性。
- `productId` 不存在或已下架 → 400/业务报错；先从公开 `GET /api/products` 取 `status=ON_SALE` 的 id。
- `orderNo` 传空串在本实例可通过；若目标站点有强格式校验，改用符合格式的**虚构**号，绝不要填他人真实订单号。
- 两次提交返回同一 id 或空 id → 只回成功码未落库，「非预期写入」不成立。
- 第二次返回「重复/已提交」类文案 → 存在幂等/去重，放大面不成立（记录写入本身仍可能成立）。
- 若管理面也返回 200，说明命中的是另一套无鉴权后台，结论口径需重新界定。

## 影响边界（如实）
- **已证**：任何外部访问者无需账号即可向发票申请队列写入任意条记录，字段含抬头 `invoiceTitle`、
  金额 `invoiceAmount`、接收邮箱 `recipientEmail`、联系方式 `contact`、备注 `invoiceRemark`，
  全部落库为 `status=PENDING` 并进入管理员「发票管理」工作流（数据源即 `POST /api/admin/invoices/list`）。
  可直接造成：队列污染/数据面垃圾、伪造开票主体诱导管理员向验证者指定邮箱开票或联系（社工与费用面）、
  无幂等无频控导致的无上限批量刷入。
- **未证**：未持管理员会话读取该记录确认其在列表中的渲染（无 admin 会话）；未验证管理端该字段
  是否存在 HTML sink（存储型 XSS 需另做静态审计）。
- **操作红线**：只用保留域邮箱（example.invalid）与自造抬头/联系人；不读改他人记录；
  单入口控制在数发之内，验证完即停。

## 同类平台推广
该型平台常见「前台业务控制器与 /api/admin/** 管理面分属两套路由树」的结构性缺陷。
遇到过 `/api/<resource>` 形式的写接口时，按同一套路三连：
① 零凭据发最小合法 body → 看是否越过鉴权直接进 handler；
② 拿回吐的自增主键/状态机/时间戳做落库 oracle，重复提交看是否 +1 且有去重；
③ 用同 host `/api/admin/**` 的 401 做阴性对照。
本任务同 host 的另一入口 `/api/manual-registrations/external`（人工登记队列）已单独成条（kb#27672），
根因同族（前台资源控制器挂在管理端鉴权之外），但端点、body 契约与 oracle 完全不同，勿混用。