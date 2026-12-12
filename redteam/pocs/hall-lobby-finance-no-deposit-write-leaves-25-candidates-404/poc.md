# /hall/api/lobby/finance 命名空间「无置付/审核写叶」判死记录

## 一、结论（一句话）

同族博彩站群 `/hall/api/lobby/finance/*` 命名空间**不存在**订单列表 / 凭证上传 / 审核 / 确认 / 置付 / 人工入账写叶。
25 个高概率语义候选 GET + POST 双方法各 1 发，全部 `HTTP/2 404 / 9B "Not Found"` 且**无任何 `x-env-backcenter-*` 响应头**；同批次同前缀的已知只读叶同期 200 + `x-env` 正常 —— 因此是「action 未挂载」，**不是网络阻断或网关拦截**。

真实充值建单面在 paycenter（`GET /dragon/phoenix/{siteCode}`、`/top/v2/submit/{pback,wopen}`），凭证上传面在 `/hall/api/finance/certify/uploadpay` 与 `/hall/api/backstage/upload`。伪造入金不要把预算投在 lobby/finance 命名空间。

## 二、为什么这条阴性值钱

伪造入金类任务的常见错误是：拿到 `getPayFieldOss` 的渠道字段契约后，顺着同一前缀猜「有没有订单列表/审核/置付」，然后花大量请求去爆破 action 名。本条把这条路一次判死，并把「未挂载」与「已挂载但空集合」的判据钉死，避免两类误判：

- 把 `200 / 172B` 的 `{"code":1,"msg":"success","data":{}}` 当成「接口不存在」（实际是 handler 正常执行、该档无数据）
- 把 `404 / 9B` 当成「被 WAF 挡了」（实际是路由未注册，看 `x-env-*` 有无即可分辨）

## 三、前置

- 直连：`curl -sk --noproxy '*' --http2`（js.pk177.win 对平台代理常 TLS 握手失败）；串行间隔 ≥2.5s。
- 零凭据即可（判死不需要 token；2860 实例删 token 头后只读叶仍 200）。
- 必须打 **api_domain**，不要打主站前端域（SPA 会回 404/310B，全表假阴性）。

## 四、步骤：先建两个基线，再打候选表

```bash
API=https://js.pk177.win
C=(--noproxy '*' -sk --http2)
H=(-H 'siteCode: 2860' -H 'domain: pk177.win' -H 'platformType: 5' -H 'language: en' \
   -H 'currency: PKR' -H 'x-version: 7.6.53' -H 'x-data-mode: json_cipher' \
   -H 'Origin: https://pk177.win' -H 'Referer: https://pk177.win/')

# a) 未挂载基线（必须 404 / 9B / 无 x-env-*）
curl "${C[@]}" "${H[@]}" "$API/hall/api/lobby/finance/qaRnd76876zz" -D - -o /dev/null

# b) 已挂载阳性（必须 200 / 大字节 / x-env-backcenter-biz-finance: 0）
curl "${C[@]}" "${H[@]}" "$API/hall/api/lobby/finance/getSiteGuaranteeRule" -D - -o /dev/null
#    或：/hall/api/lobby/finance/getPayFieldOss?useType=400 → 200/123052B + 同 x-env
```

基线同时满足 ⇒ 网络与网关正常，后续 404 全部可归因为「未挂载」。

## 五、候选表（每个 action 发 GET 与 POST 空体各 1 次）

```
index                  getInfo               order/list            deposit/list
config/get             payChannel/list       getDepositOrderList   getOfflineOrderList
getManualOrderList     getArtificialOrderList auditDepositOrder    confirmDeposit
manualDeposit          getPayChannelList     getSiteWithdrawRule   uploadVoucher
getVoucherList         getPayTypeList        getOrderList          getRechargeOrderList
updateOrderStatus      confirmOrder          getWithdrawOrderList  savePayConfig
auditPayOrder          manualCredit          getPayOrderList       getUtrConfig
notifyList
```

## 六、判读

| 响应 | 含义 | 处理 |
|---|---|---|
| 404 / 9B `Not Found` / 无 `x-env-*` | **未挂载** | 本表结论适用，别再猜同前缀 |
| 200 / 172B / 解出 `{"code":1,"data":{}}` / 有 `x-env-*` | 已挂载、该档空集合 | 换参数/换档位继续 |
| 200 / 大字节 / 有 `x-env-*` | 已挂载有数据 | 单条深挖，本条结论对它不适用 |
| 401 / 403 / 41009x / 有 `x-env-*` | 已挂载但被鉴权拦 | 属于「有门」而非「不存在」，需另判 |

**只发一次就下结论是错的**：GET 与 POST 都要发（同族存在大量「GET 通 POST 404」的方法错位，反之亦然），且必须先有基线 b。

## 七、失败时的常见原因

1. **打主站前端域**：`https://pk177.win/hall/api/...` 回 SPA 404/310B，全表假阴性。必须 api_domain（js.pk177.win）。
2. **走平台代理**：该域对代理 TLS 握手失败或改写响应；一律 `--noproxy '*'`。
3. **缺 `siteCode` / `domain` / `platformType`**：会落到别的站点配置，可能全表 4100xx，看起来像「全都不存在」。
4. **把 200/172B 当未挂载**（最常见误判，见第六节）。
5. **把 404 当被墙**：看 `x-env-*` 与同期阳性叶即可排除。

## 八、实测证据（siteCode 2860，2026-11-11）

```
GET  /hall/api/lobby/finance/qaRnd76876zz              → 404 / 9B  "Not Found" / 无 x-env-*
GET  /hall/api/lobby/finance/getSiteGuaranteeRule      → 200 / 10416B / x-env-backcenter-biz-finance: 0
GET  /hall/api/lobby/finance/getPayFieldOss?useType=400→ 200 / 123052B / 同上 + x-env-backcenter-gateway-external: 0
25 个候选 × GET + POST 空体                            → 全部 404 / 9B / 无任何 x-env-backcenter-*
```

同批零凭据可读的只读叶（说明网关与网络正常）：`getSiteGuaranteeRule` 200/10416B、`getPayChooseBank` 200、`getSiteCurrencyExchangeRateForOss?siteCode=2860&queryRateType=1` 200、`getBankCurrencyAutoMappingCardNoRule` 200、`getPayConfig` 200（GET/POST 均可）。

逐发报文落盘：`/root/artex/data/tasks/194/i76876/raw/{M1_miss_random_GET, ..., W1_getOrderList_GET, ..., P8_notifyList}.{req,hdr,body}`，可逐发重放。

## 九、相关条目

- kb#772 `hall-lobby-finance-getpayfieldoss-zerocred-channel-field-con`（同命名空间的**阳性**读叶：getPayFieldOss 零凭据字段契约，含四态判型与 2860/1386/1565 三实例）
- kb#27414 `paycenter-dragon-phoenix-hardcoded-signkey-real-order-persis`（充值建单真实落点）
- kb#27332 `cocos-lobby-wopen-get-hardcoded-signkey-forge`（`/top/v2/submit/wopen` 硬编码签名钥）
- kb#608 `hall-api-finance-certify-uploadpay-zerocred-public-oss-pay-w`（凭证上传真实落点）