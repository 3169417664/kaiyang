## 前置条件
- 目标为 T1 广告联盟 LandingSDK 埋点后端 `oevent-tracking-service`（Spring Boot），路由前缀 `/dcserv`。
- 真实 App 落地页 `uzmbxh.sotbbublib.vip` 由导航站 jiejie.fm → CloudFront 跳转壳 → `.vip` 跳转壳 到达；直连该 host 即可。
- 完全匿名，无需 token/Cookie/sign；本机有代理务必 `--noproxy '*'`。

## 请求 / 命令
```bash
B=https://uzmbxh.sotbbublib.vip
# ① SpringDoc 全量接口文档（判据：200，57800B，title=api接口模块 API）
curl -sk --noproxy '*' "$B/dcserv/v3/api-docs"

# ② 匿名事件上报（判据：code:0 success）
curl -sk --noproxy '*' -X POST "$B/dcserv/api/eventTracking/batchReport.json" \
  -H 'Content-Type: application/json' \
  --data '[{"event":"landing_page_view","app_id":"JHA-056","landing_page_id":"B","channel":"","uid":0,"sid":"x","client_ts":1700000000,"device":"PC","device_id":"x"}]'

# ③ 匿名数据端点（返回 AES-GCM 密文而非 401/403 = 无鉴权）
curl -sk --noproxy '*' -X POST "$B/dcserv/api/event/adStat/appId/list" -H 'Content-Type: application/json' --data '{"date":"2026-11-12"}'
curl -sk --noproxy '*' -X POST "$B/dcserv/api/channel/getChannelRealtimeList" -H 'Content-Type: application/json' --data '{"appId":"JHA-056","channelCodeList":[],"queryStartTime":"2026-11-01","queryEndTime":"2026-11-13"}'
curl -sk --noproxy '*' "$B/dcserv/api/health"
```

## 判据
1. `/dcserv/v3/api-docs` 200 且 body 为完整 OpenAPI JSON（30 paths，含 `/api/advertise/*`、`/api/channel/*`、`/api/event/*`、`/api/user/ltv/*`、`/api/detectionConf/update`、`/api/eventTracking/exportSettlementDetail`）。
2. `batchReport.json` / `report.json` 匿名 POST 返回 `{"code":0,"msg":"success"}`。
3. 数据端点返回 AES 密文（HTTP 200，body 为 base64，非 JSON 错误/401），证明请求已被业务处理、无鉴权拦截。
4. 密文解密：前端硬编码密钥（图片用 AD_IMAGE_KEY=525202f9149e061d 走 AES_ECB；API 信封密钥需从前端 assets bundle 提取，T1 同族域群密钥前缀 aa2ff4b8/d406afde，本 dcserv 具体 32B 密钥待进一步定位）。

## 价值与后续
- SpringDoc 文档完整暴露广告/渠道/结算/留存/LTV 数据模型与参数，可直接构造查询。
- 数据端点匿名可调 → 拿到解密密钥即可离线读取广告投放、渠道漏斗、结算明细、App DAU/留存、用户 LTV 等全量业务数据。
- `/api/detectionConf/update`（写入）与 `/api/eventTracking/exportSettlementDetail`（导出）为高危目标，需优先验证。

## 失败常见原因
- `--noproxy '*'` 缺失：走了代理拿不到源站响应。
- GET 打 POST 端点：返回 `{"code":1005,"msg":"...method ... is not supported"}` 属正常，改用正确 HTTP 方法。
- 空 body/空数组：返回 `code:1001` 参数错误，需带合法字段结构。
- 解密 InvalidTag：密钥不匹配或 nonce/tag 切分错误（AES-GCM 结构=nonce(12B)+ct+tag(16B)，body 为无 padding base64，需补 `=`）。