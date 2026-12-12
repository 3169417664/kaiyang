# playarc.cloud `/fx/ledger/health`：免鉴权泄露资金账本服务内部配置与 ETH 收款地址

## 一、前置条件
- 无需任何凭据 / Cookie / X-Api-Key，外网 443 可达即可。
- `curl --max-time 20~40 -s -D -`，请求间隔 1.2~5s（Cloudflare 限速时会返 `HTTP=000`，属限速伪影，降速复核，不要误判为不可达）。

## 二、主判据（一行命令）
```bash
curl -s -D - https://<host>/fx/ledger/health
```
实测：
```
HTTP/2 200
content-type: application/json; charset=utf-8
content-length: 171
{"status":"ok","service":"playarc-ledger","version":"0.4.1",
 "deposit_address":"0xd758d81df89bb0334a6c9d3e39ede888f2...b274",
 "confirmations_required":6,
 "pa_per_eth":1000000}
```
泄露四类非公开信息：
| 字段 | 价值 |
|---|---|
| `deposit_address` | 账本服务的**真实入金收款地址**（非前端公示的那个） |
| `confirmations_required: 6` | 入金确认策略，可用于判断「未确认即到账」类时序滥用是否可行 |
| `pa_per_eth: 1000000` | 内部记账**锚定汇率**，配合站内其他汇率（如 geny/IRT、usd/IRT）可反推内部定价与套利空间 |
| `service` / `version` | 精确版本 `playarc-ledger 0.4.1`，可匹配 CVE、绘制内部服务拓扑 |

## 三、三条对照（缺一条就可能误判，必须都跑）

### ① 兄弟端点对照：证明是「探针单独豁免」而非整段无鉴权
```bash
curl -s -o /dev/null -w "%{http_code} %{redirect_url}\n" https://<host>/fx/ledger/health
# → 200（无 redirect）

curl -s -o /dev/null -w "%{http_code} %{redirect_url}\n" "https://<host>/fx/ledger/balance?currency=PA"
# → 302 https://<host>/admin/login?ReturnUrl=%2Ffx%2Fledger%2Fbalance

curl -s -X POST -H 'Content-Type: application/json' -H 'Idempotency-Key: probe-1' \
  -d '{"amount":1,"currency":"PA","ref":"probe"}' -o /dev/null -w "%{http_code} %{redirect_url}\n" \
  https://<host>/fx/ledger/spend
# → 302 .../admin/login?ReturnUrl=%2Ffx%2Fledger%2Fspend

curl -s -o /dev/null -w "%{http_code} %{redirect_url}\n" https://<host>/fx/ledger/v1/bonus/link-complete
# → 302 ...ReturnUrl=%2Ffx%2Fledger%2Fv1%2Fbonus%2Flink-complete

curl -s -o /dev/null -w "%{http_code}\n" https://<host>/fx/ledger/healthz
# → 404（同族拼写不存在，排除"整段路由通配放行"）
```
⇒ 同前缀下除 `health` 外全部 302 到后台登录页，`health` 是被**单独豁免**的放行端点。

### ② 公开性对照：证明泄露的是服务端配置而非已公开信息
```bash
curl -s https://<host>/fx/pa-topup-v1/index.html | grep -oiE '0x[0-9a-f]{40}'
# → 0x8f49dceb791d2f9982094b1aa9a82c8383f54703     ← 公开充值页用的是另一个地址
```
`health` 返回的地址在前端全部匿名可读资源中**零命中** ⇒ 非公开。

### ③ 身份无关性对照：排除「按身份定制」
```bash
curl -s -H 'Origin: https://evil.example' https://<host>/fx/ledger/health   # 同 171B 同字节
curl -s -A 'curl/8.0' https://<host>/fx/ledger/health                       # 同 171B 同字节
curl -s 'https://<host>/fx/ledger/health?verbose=1'                         # 同 171B 同字节
```

## 四、证伪条件（出现任一即本条不成立）
1. 无 Cookie 时 `health` 返回 302/401 而非 200；
2. 响应体只有 `{"status":"ok"}`，不含 `deposit_address` 与 `pa_per_eth`；
3. `deposit_address` 能在任一匿名可读页面 / JS 中检索到（则属已公开信息，不构成泄露）；
4. 变更 UA / Origin / Cookie 后响应结构发生变化（则属按身份定制）。

## 五、影响判定（为什么 medium 而非 low）
泄露的不是"存活状态"，而是资金链的三个可直接利用参数：
1. 收款地址是账本服务的**真实入金地址**；
2. `confirmations_required=6` 暴露入金确认策略，可用于构造「未确认即到账」的时序滥用判断；
3. `pa_per_eth=1000000` 是内部记账锚定汇率，配合已知的站内汇率即可反推内部定价与套利空间；
4. `service`/`version` 给出可精确匹配 CVE 与内部服务拓扑的情报，且该服务与主站应用**属独立部署**（门型完全不同：Cookie 302 而非 `X-Api-Key` 102B），暴露出 `/fx/ledger/**` 这条从未被登记的后端照面。

## 六、失败时的常见原因
- **302 到 /admin/login**：已修复或该部署未豁免 health（本条证伪）。
- **200 但 body 极简（只有 status）**：health 已瘦身，不含敏感字段（本条证伪）。
- **404**：路径变了（注意 `/fx/ledger/health` 与 `/ledger/api/v1/*` 是**两套不同的服务/路径前缀**，后者见 kb#946，勿混淆）。
- **`HTTP=000` 或 403 挑战页**：Cloudflare 限速/质询，降速到 3~5s 重试，或换出口；不要用高频并发。
- **把 `healthz` 的 404 当成端点不存在**：`healthz` 是同族拼写的阴性对照，正主是 `health`。

## 七、修复建议
`health` 只返回 `{"status":"ok"}`（或要求内部鉴权 / 仅内网可访问），不输出收款地址、确认数、汇率与服务版本；如确需给负载均衡探活，改用独立内网端口。