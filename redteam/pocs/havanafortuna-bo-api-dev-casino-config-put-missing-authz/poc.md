# bo-api-dev casino 配置 PUT 写路由缺失鉴权

## 结论
`/api/v1` 管理路由的鉴权守卫漏挂，范围是 6 条 casino 配置写路由：

| 方法 | 路径 | 作用 |
|---|---|---|
| PUT | /api/v1/casino/game | 编辑赌场游戏记录 |
| PUT | /api/v1/casino/provider | 编辑供应商记录 |
| PUT | /api/v1/casino/toggle/game | 游戏上下架开关 |
| PUT | /api/v1/casino/toggle/provider | 供应商开关 |
| PUT | /api/v1/casino/toggle/category | 分类开关 |
| PUT | /api/v1/casino/toggle/aggregator | 聚合器开关 |

零凭证 + 空 JSON 即直接进入 controller/service，Sequelize 因 WHERE 里 id 为 undefined 抛 500：

```
PUT /api/v1/casino/toggle/game HTTP/1.1
Host: bo-api-dev.<主域>
Content-Type: application/json

{}
```
```
HTTP/1.1 500
{"data":{},"errors":{"statusCode":500,"error":"InternalServerError",
  "message":"WHERE parameter \"id\" has invalid \"undefined\" value","code":1004,
  "explanation":"An unexpected error occurred while processing your request..."}}
```

## 为什么这算鉴权缺失（而不是垃圾 500）
- 同批管理写路由（PUT /package/reorder、PUT /bonus/drop-bonus、
  POST /wallet/approve/withdrawal、settings/*、user/verify-phone 等共 98 组）
  在同一时刻、同一空 body 下统一返回 403 `UnAuthorize(3018)`。
- 500 的报错文本来自 Sequelize 查询构造阶段，说明**守卫层已被越过**，
  代码路径走到了 model 查询；若守卫在位，永远看不到这句。
- 由此排除“dev 环境整体不鉴权”的误判。

## 复现（零副作用口径）
```bash
BASE=https://bo-api-dev.<主域>/api/v1
for p in casino/toggle/game casino/toggle/provider casino/toggle/category \
         casino/toggle/aggregator casino/game casino/provider; do
  printf '%-28s ' "$p"
  curl -sk --noproxy '*' -m 20 -X PUT "$BASE/$p" \
    -H 'Content-Type: application/json' -d '{}' -w ' HTTP %{http_code}\n' | head -c 300; echo
  sleep 1
done
```
六条全应回 500/1004。随后跑对照组（见 usage）确认 403/3018。

## 路由是怎么找到的
bo-dev 管理前端 chunk 里带有 method 矩阵（路径 + HTTP 动词），
从 bundle 提取后用零凭证逐条探测，得到 172 条方法矩阵记录；
以 403（有守卫）/ 500+业务码（无守卫）/ 404（方法不匹配）三分类即可高信噪地筛出漏网点。
产物：`data/tasks/51/i11347/dev_methods.jsonl`。

## 影响面与限制
- 影响：任何能访问该 dev ALB 的人可按 id 改写/切换赌场游戏、供应商、分类、聚合器的
  记录与上下架状态，可导致前台游戏目录缺失/异常、供应商路由被切走（影响业务面，
  也可能干扰出款链路里的游戏侧对账）。
- 限制：
  1. 本轮按只读/低影响口径，未对真实记录执行 toggle —— 因此定性是
     “处理逻辑在无凭证下可达且可写（仅缺 id）”，而非“已实际改动某条记录”。
  2. 仅 dev 环境实测；生产 `bo-api.<主域>` 同名路由的守卫状态未验证，
     不能拿 dev 结论直接套 prod（生产另有 Cloudflare 门禁与 UA/Referer 口径）。

## 同类参照
同一主机另一条漏网路由 `POST /api/v1/wallet/reject/withdrawal`（缺鉴权，
返回业务码 3039 而非 403）见知识库条目
`havanafortuna-bo-api-dev-wallet-reject-withdrawal-missing-au`（id=831），
两者是同一“守卫漏挂 + 业务错误码差分”母题的相邻利用点。
