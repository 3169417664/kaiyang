# /top/v2/submit/{pback,wopen} 验签未实现：只判 sign 字段存在，任意值均放行

> 来源：task#144，finding_id=855（finding_checks.verdict=verified，findings.status=confirmed）。
> **与既有条目的关系（务必区分，不要重复推导）**：
> kb#697 / kb#590 / kb#705 讲的是「Qv 签名**能算对**」（正签 → 通过 sign 门，落到 1002/318005 等商户数据层）；
> 本条结论相反且更根本：**服务端从不比较 sign 的值**，只要该字段非 null 就放行。
> 两条合起来 = 该系列站点的 sign 门由「正确算法」退化为「字段存在性检查」。
> 另有 kb#785（/pay/paysubmit/{siteCode} 签名可离线还原）、kb#781（该签名 URL 可重放）为相邻面。

## 一句话
`/top/v2/submit/pback` 与 `/top/v2/submit/wopen` 的签名校验未实现：
**合法现算 sign、随机 32 hex、用错误 signKey 现算、随机 sKey** 四种变体返回**逐字节相同**的响应
（200 / 83B `{"code":500,"msg":"数据错误,请联系技术客服","data":null,"success":false}`，md5 `267199805077`，
响应头 `X-Env-paycenter-payment: 0`），只有**完全省略 sign 字段**才被网关拦为 `312004`。
⇒ 签名门不构成任何防护边界，任意匿名方可无凭据构造充值订单提交。

## 前置条件
1) **无需有效账号**：游客 token 即可（用站点自己下发的 `b2e3d672-...` 之类 uuid，也可自造一个 uuid）。
2) **无需真实签名**：`signKey` 甚至可以从匿名接口直接取（见下），但本条不需要它。
3) 请求头固定：`siteCode: <n>` / `currency: CNY` / `language: zh` / `platformType: 5` / `x-data-mode: plain`
   / `Content-Type: application/json`。
4) **必须直连**：去掉 `http_proxy/https_proxy/all_proxy`（本机代理会让 TLS 握手 EOF）。
   curl 用 `--noproxy '*'`，Python 用 `ProxyHandler({})` / `trust_env=False`。

## 判据（四态 + 三档 oracle，缺一不足以定性）
```bash
BASE=https://<paycenter-host>       # 例：jdgj-9191-casfegsr.datangjiu.net
H=(-H 'siteCode: 526' -H 'currency: CNY' -H 'language: zh' -H 'platformType: 5'
   -H 'x-data-mode: plain' -H 'Content-Type: application/json')

# A) 任意非 null sign（此处 32 个 f，不是真 md5）
curl -sk --noproxy '*' -D- -X POST "$BASE/top/v2/submit/pback" "${H[@]}" \
  --data-binary @body_sign_ff.json -w '\n[%{http_code} %{size_download}]\n'
# 期望 200 / 83B code:500 + 头 X-Env-paycenter-payment: 0

# B) 把 sign 换成 (a) 按真实算法现算的 md5  (b) 用全 0 signKey 算的 md5  (c) 空串 ""
#    三种都必须与 A 的 body + 响应头 md5 **完全一致**（这是核心判据）

# C) sKey 改随机 4 字符（sign 保持合法）→ 仍与 A 逐字节相同（sKey 也不被消费）

# D) 完全删除 sign 与 sKey 两个字段 → 200 / 150B {"code":312004,...}，且**无** X-Env-paycenter-payment 头
```

**三档类型级 oracle**（在 openWay 缺失的深业务基线下做，用来反证"字段被解析但语义未实现"）：
| sign 形态 | 响应 |
|---|---|
| 任意字符串（`"deadbeef"*4` / `"f"*32` / `""` / `12345`） | 200 / **367B** `code:1` + `data.code=316027`「数据校验错误,请联系客服」 |
| `"sign": null` | 200 / **379B** `code:1` + `data.code=316001`「存款请求数据错误,请联系客服」 |
| **字段不存在** | 200 / **150B** `code:312004` / `err_code:4100312004`（网关层） |

⇒ 三种状态落到三个不同业务码，说明服务端**确实读取** sign 字段，只是**从不校验其值**。

## 312004 的正确归因（常见误判）
`312004`（`err_code 4100312004`）**不是**验签失败、也**不是**通道配置缺失，
而是入口/网关层对「请求体里没有 sign 字段」的统一拦截；`msg` 里的 `error` 值恒等于该次请求 `X-Trace-Id` 的前 32 位。
加上 sign 字段（任意值）即被反代到 paycenter-payment 上游（响应头出现 `X-Env-paycenter-payment: 0`）。

## 阴性/阳性对照（排除边缘兜底伪造的 200）
- `POST /top/v2/submit/zzrnd10177`（同头族同 body）→ **404 / 115B** Spring JSON，`path` 原样回显
- `GET /zzrnd10177/v2/submit/pback` → **404 / 552B** openresty
- `GET /top` → 404 / 552B openresty
⇒ 四档指纹可辨，83B/367B 的分叉是真实 handler 行为。

## wopen 一致性
`/top/v2/submit/wopen`：合法 sign → 83B/500；随机 sign → 83B/500；空串 → 83B/500；`null` → 83B/500；
省略 sign → 150B/312004。同机理同方向，缺陷不是单端点偶发。

## 中间态（别当结论）
批次中出现 `currencyCode=""` 或 `"XXX"` → 200/180B `code:312025`「你刷新了上一次的支付请求,请返回充值页面重新充值」，
之后同 token 的后续变体**粘性**返回 312025。已判明性质：**token/userId 级重复提交防护，不是 IP 封锁** ——
换全新 userId + 全新 uuid token 即解除、回到 367B/316027。
因此该批次的"无分叉"证据力弱，不可据此下结论。

## 影响边界（如实，未夸大）
签名门确实可被任意匿名方越过，但下游建单仍被站点级兜底挡住：
`openWay` 为字符串时固定 200/83B `code:500`；`openWay` 缺失/空/数字型时 316027「数据校验错误」。
叠加同任务已证 `payTypeV4` 全通道 `min_per_money/max_per_money` 为空串、`paymentid=0`、
`paymentTarget(tid/type/payTypeId)` 未取到 ⇒ **本轮未收到任何有效订单、未产生入账/上分**。
因此按「验签未实现（弱校验）」报 **medium**，而不是「充值伪造 high」。

## 失败时的常见原因
1) 拿到 312004 就以为"验签失败" → 实际是 sign 字段缺失，检查是否整个键被删/被序列化成 undefined。
2) 签名算错却仍 83B → 正常，本条就是"不算也能过"；别花时间调算法（那是 kb#697/#590/#705 的场景）。
3) 一直粘性 312025 → token/userId 级防重复提交，换新 userId + 新 uuid。
4) 走代理导致 TLS EOF → 必须 `--noproxy '*'` / `trust_env=False`。
5) siteCode 头缺失或与路径不匹配 → 卡在网关路由，到不了 handler。
6) 别用 `openWay` 为字符串的请求去判"分叉"，该形态恒 83B/500，会掩盖三档 oracle。

## 硬约束（复用时保持）
`amount` 只用 0（最多做 1/-1/100 的对照）；订单号与用户标识全用自造随机值或本会话游客自有值；
不建有效订单、不真实支付、不上分、不改任何状态；不访问任何站外支付供应商域名。