# GET /api/settings 省略 key 即零凭据导出整张配置集合（读方法裸奔，写方法 fail-closed）

## 一句话
`/api/settings` 支持精确查询（`?key=<name>`）与「缺省即全量」两种分支；省略 `key` 参数时直接返回整张 settings 集合的全部
Mongo 文档（历次实测 17 条 / 10576~10738 字节），包含订单审核阈值、Stripe 卡值 / 小时单量上限、需人工审核品牌、
封禁 IP 与封禁邮箱名单、支付方式配置等运营风控参数。名单项是**真实用户 PII**（历次复测 6~15 个邮箱 / 6~14 个 IP，随运营实时变化），
每条文档的 `updatedAt` 还暴露后台人工维护时间。

## 前置条件
- 无需账号 / Cookie / Token / API Key，公网直达 443。
- 目标为自研 API（`{"data": ...}` 包裹、`_id` 为 ObjectId、带 `__v` 版本键即 Mongo 风格；本目标为站点根域名下的 `/api/settings`）。
- 可选：目标前端 bundle 里 grep `api/settings` 确认该前缀是真实 API 而非 SPA 回落。
- 链路：必须 `curl --noproxy '*'` / `requests.Session.trust_env=False`（或 `urllib` + `ProxyHandler({})`）直连；
  该站经平台代理 TLS 握手失败，走代理会得到全阴性假结论。

## 复现（四发定性，缺一不可）
```bash
B=https://<target>
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0 Safari/537.36'

# 0) 阳性对照：精确 key 应只回单条
curl -sS --noproxy '*' -A "$UA" -H 'Accept: application/json' -w '\nLEN=%{size_download}\n' "$B/api/settings?key=terms_popup"

# 1) 负样本：不存在的 key 应回 {"data":null}（13B，排除「任何输入都回全量」的假象）
curl -sS --noproxy '*' -A "$UA" -H 'Accept: application/json' -w '\nLEN=%{size_download}\n' "$B/api/settings?key=nonexistent_key_zzz123"

# 2) 命中：完全省略 key → 走默认全量分支
curl -sS --noproxy '*' -A "$UA" -H 'Accept: application/json' -o settings_all.json \
  -w '[%{http_code} len=%{size_download}]\n' "$B/api/settings"

# 3) 方法级对照：同路径写方法应被管理员守卫拦住
curl -sS --noproxy '*' -A "$UA" -X POST -H 'Content-Type: application/json' -d '{}' \
  -o /dev/null -w 'POST=[%{http_code}]\n' "$B/api/settings"
```

python 等价（zero-proxy）：
```python
import json, urllib.request, ssl
ctx = ssl.create_default_context()
op = urllib.request.build_opener(urllib.request.ProxyHandler({}), urllib.request.HTTPSHandler(context=ctx))
req = urllib.request.Request('https://<target>/api/settings', headers={'User-Agent': '<chrome-ua>', 'Accept': 'application/json'})
d = json.load(op.open(req, timeout=20))
print(len(d['data']), d['settings']['order_approval_amount_threshold'])
```

## 判据
- 命中：200 + `application/json`，响应体顶层为 `{"data":[ ...N 条文档... ], "settings":{...同名映射...}}`
  （`data` 与 `settings` 是**同一份数据的两种写法**，去重时别重复计数）。
- 三条分支全部成立才算定性：
  - `?key=<真实key>` → 200 + 单条文档（实测 963B）；
  - `?key=<不存在>` → 200 + `{"data":null}`（13B）；
  - 省略 key → 200 + 全量数组（实测 10626B / 10576B / 10738B，均为 17 条）。
- 响应头常带 `access-control-allow-origin: *`，任意页面可跨域读。
- 文档字段并集固定为 `__v / _id / key / createdAt / updatedAt / value` 六个 —— 有这六个键就说明是原始 Mongo 文档直出（无投影、无脱敏）。

## ★ 读 / 写方法鉴权不对称（本条最值得复用的判据）
- `GET /api/settings`（零 Cookie / 零 Authorization / 零查询串）→ **200 全量**
- `POST /api/settings`（同样零凭据）→ **401 / 500**（管理员校验 fail-closed）
- 结论：这不是「整站鉴权失效」，而是**只读分支漏挂守卫**。同站其他写接口（注册、下单）鉴权正常。
- 通用手法：拿到一个「未授权可读」的配置端点后，**用同路径的错误方法（POST/PUT/PATCH/DELETE）做对照**，
  可区分「单方法守卫缺失」与「整站鉴权失效」；前者影响面收敛但仍是独立缺陷，后者可直接升一档。
  反过来也成立：某个写方法 fail-closed 不能反证同路径读方法是安全的。

## 泄露字段清单（实测形态，逐项按目标复核）
`holiday_themes`、`order_approval_amount_threshold`（订单审核金额阈值，稳定 489）、
`stripe_gift_card_max_usd`（0）、`stripe_hourly_order_limit`（2）、`stripe_test_mode`（false）、
`brands_requiring_approval`（需人工审核品牌：binance、Gift Me Crypto Global）、`delayed_orders_enabled`、`turn_off_suppliers`、
`blocked ips`（封禁 IP 表：历次 6 / 12 / 14 条）、`blocked emails`（封禁邮箱表：历次 6 / 14 / 15 条）、
`Payment Methods Web`（"Paydify, Mix"）、`Payment Methods IOS`（"Binance Pay, Mix"）、`Minimum App Version`（"1.4.5"）、
`Custom CSS`、`Payment Methods Android` …
- **条目数量不是判据**：名单随运营实时增删（同一天两次采样 6 条 vs 14 条），只看结构与 `updatedAt`。
- 封禁名单是**真实用户 PII**：同一自然人常用 `+1/+2` 别名与点号/加号变体（`x+y@` / `x.y@`）→ 说明是人工维护的
  「一人多号」处置表，可直接读出发卡站的防滥用策略与漏网形态。入库/报告一律只写数量与形态，**不写原值**。
- 该集合中**未**发现 NEXTAUTH_SECRET / JWT / stripe_sk / paypal / smtp / mongo_uri / api_key 一类密钥
  ⇒ 泄露的是业务风控配置与封禁名单，**不含签名密钥**（不要夸大成密钥泄露）。

## 增量观察：updatedAt = 后台人工操作时间
- 每条文档都带 `createdAt` / `updatedAt`，长年不变的项与当天被改的项对比即可分辨人工操作。
- 复测样本：`blocked emails` 的 `updatedAt=2026-11-12T02:54:21.179Z`、`blocked ips` 的 `updatedAt=2026-11-12T02:57:55.460Z`
  （相隔 ~3.5 分钟）→ 管理员当时正在手工封禁账号。多次采样可画出运营在线时段、封禁响应频率。
- 价值：① 判断风控是否在活跃运营；② 选运营空窗期下单；③ 若自己被封，可据 updatedAt 判断触发时点。

## 利用价值（为什么不止是「已知配置」）
- 知道订单审核金额阈值 → 可把下单金额卡在自动审核线以下，绕开人工审核；
- 知道 `stripe_hourly_order_limit` / 卡值上限 → 规划分批下单与限额规避；
- 封禁 IP / 邮箱名单 → 判断自己的出口与邮箱是否已被盯，也反证站点此前遭受过验证流量；
- 需人工审核品牌 → 优先挑免审核品牌；
- 支付方式与最低客户端版本 → 选择仍可用的支付 / 客户端通道（`stripe_gift_card_max_usd=0` 说明该通道当前关闭，
  可解释其他链路为何不通，避免误判成「利用失败」）；
- `updatedAt` → 反推后台活跃时段与风控响应节奏。

## 失败时的常见原因
1) 省略 key 返回 400 / 401 / 403 → 该实现强制要求 key 或已加鉴权（**已修复**），本条不成立。
2) 省略 key 返回 `{"data":null}` → 默认分支被改成空值，只能逐 key 枚举（回到字典穷举路线）。
3) 返回 HTML / SPA 外壳 → 命中的是前端路由回落，不是真 API；换 `Accept: application/json`，或对源站 IP + Host 直打。
4) 全量但只有几条无价值项 → 仍算配置导出，但定级要按实际内容下调（取决于是否含 PII 与可操作阈值）。
5) 别把「返回 200」当成命中：必须以 `data` 是数组且元素数 > 1 为准；也别把 `data` 与 `settings` 当成两份数据重复报。
6) 走代理出现 TLS 握手失败 / `000` → 换直连（`--noproxy '*'`、`trust_env=False`），不要误判为站点已下线。
7) 只测 GET 就写「整站鉴权失效」→ 必须补同路径 POST/PUT 对照，否则定级与影响面描述会出错。

## 通用手法
「有 `key` / `id` / `name` 参数的单条查询接口」是高发点：接口往往写成
`if (!key) return all()` 之类的缺省分支。打任何 settings / config / option / dict 类接口，
除了按字典猜 key，**先试一次完全省略参数**，并用「存在的 key / 不存在的 key / 无 key」三发对照定性；
拿到全量后额外看 `createdAt/updatedAt`（后台行为时间线）与名单类字段（PII 定级依据）。
最后补一条同路径写方法对照，确认鉴权边界到底缺在哪一层。