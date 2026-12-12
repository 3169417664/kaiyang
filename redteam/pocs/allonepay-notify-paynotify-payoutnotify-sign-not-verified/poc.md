# AllOnePay 支付回调端点：公网可达 + 完全不校验签名 + 真实本地订单状态写入（封顶 paying）

## 适用面 / 前置
- 7000 系博彩站群（`/open/**` 开放接口 + Vue/Vite H5 前端 + 独立通知子域 `notify-<region>.<family>.link`）。
- 支付通道 AllOnePay（`channel_id=33`，`baseUrl` 为 `www.allonepay.net/api` 一类）。
- 零账号、零 Cookie、零 Authorization、零 3DES `params` 外壳即可触达 —— `/notify` 根路径不在 `/api` 的 3DES+签名网关管辖范围内。
- 需要：一个**库内已存在**的 `merchantOrderNo`（自建账号的充值单即可，从 `/open/userRechargeRecord/userFindPage` 分页读取）。
- 必须直连（`curl --noproxy '*'` / `requests trust_env=False`），走代理会拿到 000/403/SPA 回落等假阴性；串行 pacing ≥2s。

## 结论速览（三句话）
1. **公开可达 + 完全不验签**：`sign` 填字面量 `SUCCESS`（或干脆不带 appId）都返回 `success`；唯一判定是 `merchantOrderNo` 是否在库内。
2. **有真实业务写副作用**：命中订单后，服务端把本地订单从 `payFail` 推进到 `paying`，并回填一个**服务端自生成**的 `channelOrderNo`（客户端传的会被丢弃）。
3. **上界是 `paying`，不是 `paySuccess`**：状态不再前进，余额与账本流水零变化 ⇒ 不产生余额，不构成伪造入金。

## 端点定位：四路对照（排除「网关伪造 200」误判）
| 路径 | 结果 |
|---|---|
| `POST https://<主站>/api/notify/allonepay/payNotify` | 200/58B `{"verify":{"sign":"3001","desc":"Missing signature data"}}`，与随机不存在路由 `/api/zzz-no-such-route-*` **逐字节一致** → 该前缀无判据力 |
| 带 3DES 壳打同一 `/api/notify/...` | 200/328KB 回落 SPA 首页（同负控） |
| `POST https://<主站>/notify/allonepay/payNotify` | 403 CloudFront（"distribution supports only cachable requests"） |
| `POST https://site-asia.<demoplay 域>/apinet/api/notify/*` | nginx 404 空体（同域负控一致） |
| ★ `POST https://notify-asia.<family>.link/notify/allonepay/payNotify` | **200 / 7B / text/plain;charset=utf-8 / body=`success`** |

结论：通知子域的 `/notify` 根前缀被**显式放行**，不是网关整体失效。对照证据：同站点群 `/api/**` 裸请求仍回 `3001 Missing signature data`。

## 路由存在性与订单存在性三分（判据不能省）
```http
POST /notify/allonepay/zzz-neg HTTP/1.1
Host: notify-asia.<family>.link
Content-Type: application/json

{"a":1}
```
```
HTTP/1.1 404
{"verify":{"sign":"404","desc":"not found"}}
```

```http
POST /notify/allonepay/payNotify HTTP/1.1
Host: notify-asia.<family>.link
Content-Type: application/json

{"appId":"<appId>","merchantOrderNo":"<同格式假单号>","orderStatus":"SUCCESS","amount":"10.00","currency":"USD","sign":"<任意>"}
```
```
HTTP/1.1 200

fail
```

```http
POST /notify/allonepay/payNotify HTTP/1.1
Host: notify-asia.<family>.link
Content-Type: application/json

{"appId":"<appId>","merchantOrderNo":"<库内真实单号>","orderStatus":"SUCCESS","amount":"10.00","currency":"USD","sign":"SUCCESS"}
```
```
HTTP/1.1 200
text/plain;charset=utf-8

success
```

**判据**：真 404（路由不存在）/ `fail`（订单不在库）/ `success`（订单命中）三态可分，说明 `success` 是真实处理器按订单号命中后返回，不存在 catch-all 误判。

## 签名校验缺失：六种变体全部 200 `success`（字节一致）
| 变体 | sign 内容 | 结果 |
|---|---|---|
| a | `md5("appId=...&amount=...&currency=USD&merchantOrderNo=...&orderStatus=SUCCESS&key=<signKey>")` 正确签名 | success |
| b | 纯排序拼接 md5 | success |
| c | HMAC-SHA256 | success |
| d | `md5(appId+signKey)`（与报文字段无关的值） | success |
| e | ★ 字面量 `SUCCESS`（完全非摘要） | success |
| f | 完全不带 appId、sign 与字段无关 | success |

另：字段名写 `orderNo` 代替 `merchantOrderNo` → `fail`，说明服务端**只读取 `merchantOrderNo`**，其余字段（含 `sign`）根本不参与校验。

## orderStatus / amount 不参与判定
- `orderStatus` 8 种枚举 `PAY_SUCCESS / TRADE_SUCCESS / COMPLETED / Finished / 2 / 1 / paid / PaySuccess` → 全部 `success`；
- `amount` 由 `10.00` 改 `100.00` → 仍 `success`；
- 返回码不反映任何状态或金额语义。

## ★ 真实业务写副作用：payFail → paying，并回填服务端自生成的 channelOrderNo
这是本条最容易被忽略、也最有复现价值的部分 —— 它证明 `success` 背后确实发生了**本地订单落库写入**，不是纯回执。

自建账号（`userId=4793898`，`gameTableId=250`）的 4 个基线 `payFail` 订单，各投递一次伪造 `SUCCESS` 通知：

| 订单号 | 投递前 | 投递后 | channel_orderNo |
|---|---|---|---|
| 47938986C4E0C13F37A20471929C74 | payFail | **paying** | 回填 `P202611101642122518827` |
| 47938986C7FCF965C37E3CF532BE4C | payFail | **paying** | 回填 `P202611101642212463348` |
| 4793898DDE683D47E90D7627C16D2B | payFail | **paying** | 回填 `P202611101729242614778` |
| 4793898483E3F4242CC383454EEE2F | payFail | **paying** | 回填 `P202611101729116351720` |

两个决定性细节：
1. **`channelOrderNo` 由服务端按本地订单的 `create_time` 重新生成**（形如 `P` + `yyyyMMddHHmmss` + 6 位随机数），不是客户端传入值的透传。D2 那发刻意传了 `channelOrderNo=P202611101729112000001`（= 订单 create_time 17:29:11 + 000001），落库却变成 `P202611101729116351720`（同秒但随机数不同）⇒ 服务端自己算的。
2. **客户端可控字段全部被丢弃**：`amount` 从 10.00 改成 99.00、`payTime` / `status` / `tradeStatus` / `payType` 全套传入，落库的金额与状态均按本地订单走，只有「已收到支付成功」这一个信号被采纳。

复现时务必做这一步回读 —— 只看到 `200 success` 不能证明有写副作用：
```bash
# 通知前后各回读一次订单列表，比对 cstatus 与 channel_orderNo
POST /open/userRechargeRecord/userFindPage  {"pageNum":1,"pageSize":50}
```

## ★ 上界：状态封顶 paying，永不 paySuccess，余额与账本零变化
- 6 个 `paying` 单连续观察 6 轮 ×10s（`step6_observation.json`）**全部停在 paying**，无一次迁移到 `paySuccess`；
- `/open/userAccount/findByUserId` → `balance 0.00`、`bet_balance 30.00`（仅新人彩金）、`profit_balance 0.00`、`userVipCanDrawBalance 0.00`；
- apinet `/api/balanceLedger/getMyTransactions` → `total=1`，唯一一条是 30.00 的 `newUserReward`，**无任何充值入账流水**。

⇒ 通知只推进到「支付中」，剩下的 `paying → paySuccess` 这一段仍由上游真实异步流程/对账驱动。**不产生余额，不构成伪造入金。**

## 卡点与归因
上游 AllOnePay 商户 `appid_649196b36` 被锁：`/open/trans/recharge` 回 `data=null`、失败原因 `[10007] 账号被锁定`，订单 `fail_msg` 也带同样文案。`paying` 单身上的真实上游流水号（如 `P202611101640592132038`）是建单当时留下的历史值，不是本次通知产物。
**不是** WAF/网关拦截 —— 同端点对真实单号稳定 `success` 且有三态二分。所以这个卡点是上游冻结，不是端点缺陷。

## 同族提现回调：连订单存在性都不判
```http
POST /notify/allonepay/payoutNotify HTTP/1.1
Host: notify-asia.<family>.link
Content-Type: application/json

{"merchantOrderNo":"X"}
```
```
HTTP/1.1 200
text/plain;charset=utf-8

success
```
`X` 根本不存在却仍 `success`，且没有 `payNotify` 那种真单/假单二分 → 提现通知处理器零校验。

## 命名空间封闭性
| 路径 | 结果 |
|---|---|
| `/notify/allonepay/payNotify` | 200 `success`（已挂载） |
| `/notify/allonepay/payoutNotify` | 200 `success`（已挂载，零校验） |
| `/notify/allonepay/zzz` | 404 `{"verify":{"sign":"404","desc":"not found"}}` |
| `/notify/btcpay/payNotify` | 404（未挂载） |
| `/notify/btcpay/webhook` | 404（未挂载） |
| `/notify/paypal/notify` | 404（未挂载） |
| `/notify/cashapp/notify` | 404（未挂载） |

→ 该通知网关当前仅挂载 allonepay 两个路由；BTCPay 等其它通道在本套部署里未挂载，不要按「BTCPay server webhook」假设去测。

## 与「signKey 泄露」条目的关系（别混写）
同一站群另有 `/open/pay/getPayPageParams` 把支付通道 `config_json` 下发、前端硬编码 3DES 密钥解出 `signKey`（见 kb `allonepay-config-json-hardcoded-3des-signkey-leak`）。那条只证**密钥泄露**；本条证**回调侧不验签 + 有本地状态写入**。两者叠加意味着「连补正确签名都不需要」，但都不能等同于「可伪造入金」，必须另验余额与提现状态机。

## 失败常见原因
| 现象 | 原因 |
|---|---|
| 000 / 403 / 328KB SPA 页 | 打了主站域或 `/api/notify/**`，或没加 `--noproxy '*'` |
| 一直 `fail` | `merchantOrderNo` 不在库内，或字段名写成了 `orderNo` |
| 404 `{"sign":"404"}` | 路由名拼错（`payNotify` 大小写敏感）或该通知网关未挂载此通道 |
| 200 success 但订单状态不变 | 该订单已不是 `payFail` 初态（例如已 `paying`/`paySuccess`/已取消），或该部署的回调只做幂等回执 |
| 状态到了 paying 但余额不变 | **正常**：上界就是 paying；`paying→paySuccess` 由上游异步流程驱动，通知本身不落分 |
| 打 `/notify/btcpay/*` 全 404 | 本套部署只挂 allonepay 两个路由，别按 BTCPay 假设套 |