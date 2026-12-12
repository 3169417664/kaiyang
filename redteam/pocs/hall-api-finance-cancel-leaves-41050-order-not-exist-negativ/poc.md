# 同族博彩站群「撤单/作废」三个叶子全阴性收口：真实待支付单被统一回 41050「Order does not exist」

> 实测环境：task#194 / finding#2426，目标 https://js.pk177.win（siteCode 2860，主站 pk177.win）。
> 阴性条目 —— **别照着打，照着判死**：这条路线（用撤单把待支付单作废/回滚）在本站族走不通。

## 0. 一句话结论

对一笔**刚刚自签建单成功、orderInfo 可正常读出 status=1「Wait to pay」**的真实订单，
三个撤单语义叶子（`transferCancelV2` / `transferCancel` / `claim/cancelOrder`）**全部返回
`41050` 系「订单不存在」**，且事后重读订单状态与资金面**逐字段不变**。
⇒ 撤单面不是「缺归属校验」，而是**整条写路径对本轮订单不可达**（身份/状态/单表口径三者至少一者不匹配），
不能升级为「任意撤单」或「零成本回滚他人订单」。

## 1. 前置（可复现的最小闭环）

1. 同族 `/hall/api` 网关 + 一枚自建正式会员会话（`accountType=2`，token=session_key + uid）。
   - `k2 = md5(session_key + uid)[:16]`，`AES-128-CBC`，`IV = 5421698523412578`，
     body = `{"encryptString": base64(...)}`，头 `x-data-mode: json_cipher`
     （plain 档用 `x-data-mode: plain` + 原样 JSON）。
   - 头族：`siteCode: 2860` / `domain: pk177.win` / `platformType: 5` / `currency: PKR` /
     `language: en` / `x-version: 7.6.53`。
2. **必须直连**：`curl -sk --noproxy '*' --http2`（该域对平台代理常 TLS 握手失败，是第一假阴性来源）；串行 ≥2.6s。
3. 一笔**自有**待支付单：`GET /dragon/phoenix/{siteCode}`（paycenter 域，signKey 自签，见 kb#27414）。

## 2. 实测序列（siteCode 2860，一单到底，全程只碰自建数据）

### 2.1 建单（ORDER17 十七键签名）

```
GET /dragon/phoenix/2860?username=<uid>&amount=100&paytype=1380188&payplatformid=90566
    &time=<now>&platformId=<pid>&gameId=<gid>&currencyCode=PKR&mobilePhone=03001234567
    &email=&cardNumber=&cardPassword=&networkMerch=&bankCode=&bankName=
    &merchCode=pkrtarsphonepay&payEntryId=103003000&cut=1
    &sign=<md5(ORDER17 + "&key=<signKey>")>
```
→ `200 / 466B`，`data.success=true`，`orderNo=210286025070000954089`，
`outTradeNo=P511305169946009600`。
（signKey 现场从公开前端 chunk 取，值形如 `fc361cdb770aeb…c896`，**勿抄死值**。）

### 2.2 基线：订单确实存在且未支付

```
POST /hall/api/finance/pay/orderInfo     # 注意本叶字段名是 snake_case
body: {"order_no":"210286025070000954089"}
```
→ `200 / 2241B`，`status=1`、`statusName="Wait to pay"`、`payedtime=0`、`notifyTime=0`。
⇒ 存在性已由读叶坐实，后续「不存在」不是取号错误。

### 2.3 三个撤单叶子（同一单号，逐个单变量）

| # | 请求 | 字段名 | 响应 |
|---|---|---|---|
| L1 | `POST /hall/api/finance/pay/transferCancelV2` | `{"orderNo":"210286025070000954089"}` | `200 / **76B**` `{"errorCode":41050,"code":0,"msg":"Order does not exist"}` |
| L2 | `POST /hall/api/finance/pay/transferCancel` | `{"order_no":"210286025070000954089"}` | `200 / **76B**`，与 L1 **逐字节相同** |
| L3 | `POST /hall/api/finance/claim/cancelOrder` | `{"claimId":"<claimId>"}` | `200 / **82B**` `{"errorCode":41050,"msg":"Order record doesn't exist"}` |

L1/L2 均为 76B 同文 ⇒ 两种命名走的是同一个判断结果（要么同一 handler，要么两个 DTO 各自解析后落到同一兜底），
**不能**据 L2 用 snake_case 就推断「字段名对上了所以只是单不存在」；也存在「状态不匹配但统一伪装成不存在」的可能，见 §4。

### 2.4 事后重读（阴性判据的核心，必须做）

- `orderInfo` 再读一次：`status` / `payedtime` / `notifyTime` **逐字段不变**（仍 status=1、两个时间戳均 0）。
- `claim/userInfo`：`claimAmount` / `totalDeposit` / `totalWithdraw` 全 `"0"`。
- `withdrawInfoV3`：`bonus` / `bonusAvailable` 全 `"0"`，`withdrawTimes` / `withdrawCount` 均 `0`。
⇒ 三个叶子**没有任何写副作用**，也没有触发资金/理赔台账变化。

## 3. 静态契约（从 chunk 抠 DTO，避免盲猜字段名）

- `claim/cancelOrder`：单键 `{claimId}`，可选头 `X-Claim-Token`
  （该头的语义见 kb#27534：**缺失即 fail-open，随手塞假票会得到 41000 假阴性**）。
- `transferCancelV2`：`{orderNo}` + p4 三件设备头（fingerprint / device_id / cache）。
- legacy `transferCancel`：`{order_no}` + 同 p4 头族。
- ⚠ `delPayInfo` **不是撤单叶**：它删的是已保存的银行卡/收款人，参数 `{id, type:0|2}`，与订单状态无关。
- 对 `/api/finance/` 域做完整 action 全表扫描：**未发现** refund / void / close / revoke 语义的其他撤单叶子。

## 4. 判读与两种解释（不要越过证据）

| 观察 | 结论 |
|---|---|
| 三个叶子全部 41050「不存在」 | 撤单写路径对本轮订单不可达（阴性） |
| 76B / 82B 两种文案长度固定 | 是业务兜底码，不是网关拦截（带 `x-env-*` 可确认进了 handler） |
| 事后状态与台账全不变 | 无写副作用，不构成资金风险 |

**为什么真实订单会回「不存在」——两种可能，本轮未区分（如实记录）：**
1. **单表/单类型过滤**：撤单叶只查某类订单（如已支付档、或某 payType 子表），待支付存款单不在其视图内；
2. **状态机前置条件不满足**：只允许「已支付/已回调」档撤单，不匹配时统一伪装成 41050。

⇒ 因此**不能**把 41050 当作「订单不存在」的通用 oracle 使用（会与 §2.2 的真实读叶结论直接矛盾）；
要判存在性，一律用 `orderInfo` / `orderInfoV2` / `orderListV4` 这些读叶。

## 5. 证伪条件（触发即重开，别急着结论）

1. 任一撤单叶对同一 orderNo 返回 `code:1` 或 `success:true` ⇒ 阴性结论失效，立即转正向并核对订单状态；
2. 事后 `orderInfo` 的 `status` / `payedtime` / `notifyTime` 任一变化 ⇒ 存在写副作用，升级评估；
3. `claim/userInfo` 或 `withdrawInfoV3` 任一金额字段非 `"0"` ⇒ 升级 critical 并停投；
4. 换 siteCode / 换构建后 76B、82B 的文案或长度变化 ⇒ DTO 口径已变，需重新抠 chunk 再测。

## 6. 失败时的常见原因（假阴性来源）

1. **走代理**：该域对平台代理常 TLS 握手失败；必须 `--noproxy '*' --http2`。
2. **字段名混用**：`orderNo`（V2）/ `order_no`（legacy + orderInfo）/ `claimId`（claim 族）三者不通约，写错会落到别的分支。
3. **给 claim 族随手加 `X-Claim-Token`**：会得到 99B/41000 的网关兜底（见 kb#27534），不是「订单不存在」。
4. **信封档错**：json_cipher 与 plain 混用会回 41050「解析包异常」，与「订单不存在」同为 41050 但字节数不同 —— **按字节数区分**。
5. **打主站前端域**：`pk177.win/hall/api/*` 回 SPA 404，全表假阴性；必须 api_domain（`js.pk177.win`）。

## 7. 关联条目

- kb#27414 —— 同族 `/dragon/phoenix/{siteCode}` 自签建单（本条的上游；订单来源）
- kb#27479 —— 前端 chunk 暴露 `transferCancelV2`/`orderInfoV2` 调用封装 + p4 设备头契约
- kb#27493 —— `/hall/api/lobby/finance` 命名空间 25 个置付语义候选全 404（**另一个**阴性：不是同一条）
- kb#27534 —— claim 族 `X-Claim-Token` 缺失 fail-open（解释为什么 claim 侧探针不要塞假票）

## 8. 复用价值

同族站群接到「能不能把待支付单作废/回滚/退款」这类假设时，**本条可直接判死**：
不要花预算在 `transferCancel*` / `claim/cancelOrder` / `delPayInfo` 上；
把预算转到①建单侧（签名/金额）、②回调侧（notify 验签）、③上传侧（凭证写 OSS）——
这三处才是同族历史阳性集中的地方。