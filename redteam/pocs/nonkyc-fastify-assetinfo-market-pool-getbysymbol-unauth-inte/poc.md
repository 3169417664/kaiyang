# nonkyc.io Fastify API 新增匿名内部文档出口：asset/info + market/pool getbysymbol

## 与既有条目的关系（先看这里）
- 已有 `nonkyc-fastify-api-v2-asset-internal-doc-unauth`（id 39475）覆盖 `/api/v2/asset/{getlist,getbyticker,getbyid}`。
- 本条是**同一内部数据面的新增冗余出口**，覆盖另两个此前未登记的控制器，并补上 `asset/info` 这个 openapi 文档化入口：
  - `/api/v2/asset/info?id|ticker`  → 72~83 键
  - `/api/v2/market/getbysymbol/{symbol}` → 60 键
  - `/api/v2/pool/getbysymbol/{symbol}`   → 58 键
- 结论：**只修 `/asset/getlist` 的字段裁剪不收敛**，同一批内部字段在 market / pool 的"按 symbol 查详情"路由上照旧匿名可读。

## 适用面
nonkyc.io 的 Fastify 部署：`api.nonkyc.io`、`ws.nonkyc.io`、`mobileapi.nonkyc.io`（同一套代码路径、同一内部数据面，响应逐字节一致）。
通用化：任何交易所把撮合引擎参数 / 多租户分配 / 流动性池内部状态直接序列化到"按 symbol 查详情"的公开路由上，同样适用本节判据。

## 前置条件
- 目标 443 可达；**无需账号 / Cookie / Token / API key**。
- 执行机有系统代理或 TUN 时必须 `curl --noproxy '*'` 直连（经代理会改写或代答 → 假阴性）。
- 串行请求，start-to-start ≥ 2s。
- CF 会按未解码原始路径前缀拦 `/xxx/yyy` 形态；带子段斜杠时需 `--path-as-is` + `%2F`。本条三个入口为 `?query` 或 `/action/{symbol}` 形态，通常可直接打。

## 请求

```bash
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36'
H=https://api.nonkyc.io

# 0) 路由标定
curl -sS -D - -o /dev/null --noproxy '*' -A "$UA" "$H/api/v2/time"                # 期望 200 ~28B
curl -sS -D - -o /dev/null --noproxy '*' -A "$UA" "$H/api/v2/zz_probe_$RANDOM"    # 期望 404 0B

# 1) asset 控制器 —— 文档化入口（openapi 里有），两种查法
curl -sS --noproxy '*' -A "$UA" "$H/api/v2/asset/info?ticker=BEAM" -o asset_by_ticker.json -w '%{http_code} %{size_download}\n'
# 期望 200 + 3290B 级；含 maintenanceNotes / isDelisting / delistingStartsAt / delistingEndsAt / isPrivate

curl -sS --noproxy '*' -A "$UA" "$H/api/v2/asset/info?id=642ee3ebd76a64b463b86c07" -o asset_by_id.json -w '%{http_code} %{size_download}\n'
# 期望 200 + 3123B 级、72 键；含 delistingNotes/depositNotes/withdrawalNotes/withdrawFee/addressRegEx/securityConfirmsRequired

# 2) market 控制器 —— 客户端路由表里的"按 symbol 查市场"
curl -sS --noproxy '*' -A "$UA" "$H/api/v2/market/getbysymbol/BTC_USDT" -o market.json -w '%{http_code} %{size_download}\n'
# 期望 200 + 1773B、60 键

# 3) pool 控制器
curl -sS --noproxy '*' -A "$UA" "$H/api/v2/pool/getbysymbol/ZKAS_USDT" -o pool.json -w '%{http_code} %{size_download}\n'
# 期望 200 + 1822B、58 键

# 4) 公开视图对照（关键：证明上述字段属内部面）
curl -sS --noproxy '*' --path-as-is -A "$UA" "$H/api/v2/market%2Flist" -o market_list.json -w '%{http_code} %{size_download}\n'
# 期望 200，24 键，无 engineId/assignedWebsites/pauseBuys/pauseSells/isExcluded/maxAllowedPrice
curl -sS --noproxy '*' --path-as-is -A "$UA" "$H/api/v2/pool%2Flist" -o pool_list.json -w '%{http_code} %{size_download}\n'
# 期望 200，25 键，无 engineId/bandLow/bandHigh/constantProduct/liquidityScore/poolOwner/website/isPrivate

# 5) 字段差分（一眼看出内部面）
python3 - <<'PY'
import json
m  = json.load(open('market.json'))
ml = json.load(open('market_list.json'))
ml = ml[0] if isinstance(ml, list) else ml
print('market internal-only:', sorted(set(m) - set(ml)))
p  = json.load(open('pool.json'))
pl = json.load(open('pool_list.json'))
pl = pl[0] if isinstance(pl, list) else pl
print('pool internal-only:', sorted(set(p) - set(pl)))
PY

# 6) 三主机横向（同代码路径）
for h in api ws mobileapi; do
  for u in "asset/info?ticker=BEAM" "market/getbysymbol/BTC_USDT" "pool/getbysymbol/ZKAS_USDT"; do
    curl -sS --noproxy '*' -A "$UA" "https://$h.nonkyc.io/api/v2/$u" -o /tmp/$h.$(echo $u|tr '/?=' '___') \
         -w "$h $u %{http_code} %{size_download}\n"
  done
done
```

## 判据（关键在字段集，不在状态码）

### asset/info —— 内部资产文档
命中必须出现（任意多个）：`maintenanceNotes`、`delistingNotes`、`delistingStartsAt`、`delistingEndsAt`、`isDelisting`、`isPrivate`、`isSpecialTreatment`、`withdrawFee`、`withdrawFeeAsset`、`withdrawFeeCostAsset`、`depositNotes`、`withdrawalNotes`、`depositNotesSpecial`、`withdrawalNotesSpecial`、`addressRegEx`、`securityConfirmsRequired`、`childOf`。
对照 `/api/v2/asset/list`：仅 7 字段。

典型命中响应体（BEAM）：

```json
{"maintenanceNotes":"Wallet bug that could be manipulated to immediately send funds back",
 "isDelisting":true,"delistingStartsAt":1793997283163,"delistingEndsAt":1796601602358,
 "isPrivate":true,...}
```

### market/getbysymbol —— 市场引擎/多租户运营面
命中必须出现：`engineId`（撮合引擎号）、`assignedWebsites`（所属租户 ObjectId，如 `629b1213681675f1a93444f4`，可反查白标站点归属）、`pauseBuys`/`pauseSells`（交易开关）、`isExcluded`、`maxAllowedPrice`/`minAllowedPrice`（价格带宽）、`lineChart`。
对照 `/api/v2/market%2Flist`：24 字段，上述全无。

### pool/getbysymbol —— 流动性池内部参数
命中必须出现：`engineId`、`bandLow`/`bandHigh`/`bandPrice`（做市带宽 = 做市策略区间）、`constantProduct`、`liquidityScore`、`poolOwner`、`website`、`isPrivate`。
对照 `/api/v2/pool%2Flist`：25 字段，上述全无。

字段集差异 = 判定成立的唯一依据；只看 200 会把公开行情视图误报成内部面。

## 影响
- 未公告的资产下架/维护计划与原因（含"钱包 bug 可被操纵直接转走资金"这类内部风险说明）。
- 私有 / 特殊处理资产名单、提现费内部结构、地址正则与二次确认要求。
- 撮合引擎编号 → 可推断交易所多引擎架构与容量划分。
- 租户/白标站点 ObjectId 分配关系（哪个白标站点挂哪个市场）。
- 做市池的 band 区间、恒定乘积与流动性评分 → 反推做市策略与深度。
- 三主机同一内部数据面 → 影响面按三主机合并计算；修一处不收敛。

## 失败原因排查
| 现象 | 判断 |
|---|---|
| 403 + 8KB 级 HTML 品牌页 | CF 自定义路径规则拦截（不是路由不存在）；换 `%2F` + `--path-as-is` 再打 |
| 404 + 0B | 该主机未挂载该 action，或 vhost/前缀打错 |
| 200 但字段少（≈公开视图字段数） | 已做字段级脱敏，不能定级 info-expose |
| 体积/字段被改写、content-length 异常 | 走了 mitm 代理；务必 `--noproxy '*'` |
| symbol 报错 / 空对象 | symbol 必须取自目标站真实交易对（用 `/market%2Flist` 现取，形如 `BTC_USDT`），不要猜 |
| 三主机体积不同 | 价格/时间戳随刷新变化属正常；按键名集合与字节数级判等 |