# 博彩会员站充值「静默建单」复现手册

## 1. 前置条件
- 已登录会员会话（本靶 POST /doLogin 200 code=200）。会话无效时 checkBalance 不会返回 code=2400。
- 能拿到 GET /transaction 页面内联 `_token`（Laravel 风格 CSRF）。
- **不要**带 `X-XSRF-TOKEN` 头（带了会 401）；只带表单里的 `_token`。
- 前置有 DataDome：需 curl_cffi(chrome131 指纹) + 目标地区住宅出口（本例印尼 SOCKS5），否则 403。
- 请求头建议：`X-Requested-With: XMLHttpRequest`、`Referer: https://<host>/transaction`。

## 2. 步骤（顺序执行，全程同一条出口 IP / UA）

### 2.1 核对会话与余额（先确认为零余额，排除自有资金干扰）
```
POST https://<host>/transaction/checkBalance
X-Requested-With: XMLHttpRequest
Referer: https://<host>/transaction

_token=<page token>
```
期望：`{"success":true,"code":2400,"balance":0,"commonWd":0,"pokerWd":0}`

### 2.2 提交一笔低于通道下限的充值
```
POST https://<host>/transaction/deposit
Content-Type: application/x-www-form-urlencoded

_token=<page token>&bankMember=utama&bank=<bankUuid>&walletDestination=main&amount=10&phoneCreditMode=&notes=
```
bank 值从 /transaction 页面通道列表里取（形如 `e04f73d8-489f-4b77-97c3-ffbc12dd5b73`）。

**关键现象**（缺陷所在）：
```
200 {"success":true,
 "data":{"refId":null,"qrcode":null,"redirectUrl":"",
 "fbq":{"value":10,"currency":"IDR"}},
 "message":"Deposit Anda sukses dikirim"}
```
服务端宣告"提交成功"，但 refId/qrcode/redirectUrl 全部为空 —— 无任何支付要素。

### 2.3 查历史确认落库状态与状态机
```
POST https://<host>/transaction/getDepositHistory
_token=<page token>&startDate=YYYY-MM-DD 00:00:00&endDate=YYYY-MM-DD 23:59:59&historyType=deposit
```
观察演进：
- 刚创建：`{"CreatedAt":"...20:05:35","AmountProcessed":10,"Status":0}`（Status=0=待支付）
- 约 2 分钟后同单：`ProcessedAt=...20:07:31, Status=2`（Rejected，自动拒绝）

### 2.4 挂单死锁观察（可选，成本高，约 45 分钟）
存在未终结的 Status=0 挂单时，后续新充值会被 2103/2104 业务码拒绝，直到旧挂单自然过期。本例 amount=5 旧单 20:03:59 终结为 Status=2 之前，新单被持续拒绝。

## 3. 判据（三条同时成立才算"静默建单"成立）
1. deposit 返回 `success:true`；
2. data 中 `refId=null 且 qrcode=null 且 redirectUrl=""`（无支付要素）；
3. getDepositHistory 同单先 Status=0，随后自动变 Status=2。

**重要定性**：这是「成功回执但不可支付」的事务完整性缺陷，**不是资金到账**。写入报告/记录时必须写"未成功"或"回执与状态不一致"，不得写成功。

## 4. 通道区间错配（缺陷根因线索）
前端通道渲染 `data-min="5" data-max="5000"`，而该通道实际 embed 配置 `minAmount=10000`。站点侧允许的最小充值额远低于上游通道下限，导致所有低于 10000 的充值都进入"静默建单 → 自动拒绝"路径。

## 5. 失败/常见原因
- 403 + DataDome 挑战：指纹不对或出口非目标地区住宅 IP。
- 401：误带了 `X-XSRF-TOKEN` 头，去掉。
- checkBalance 非 code=2400：会话失效，重新 POST /doLogin。
- deposit 返回 2103/2104：存在旧挂单未终结，等其过期或等风控释放。
- 若 refId/qrcode 非空：说明金额落在通道有效区间内，本次不触发该缺陷，换低于 minAmount 的金额。
