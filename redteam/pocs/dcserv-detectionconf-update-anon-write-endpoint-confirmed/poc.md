# 前置条件
- 目标 oevent-tracking-service 微服务，路由前缀 /dcserv，真实落地页 uzmbxh.sotbbublib.vip（jiejie.fm → CloudFront → .vip 跳转链到达）
- 完全匿名，无需 token/Cookie/sign；curl 加 --noproxy '*'

# 请求/命令（本次实测回显）
```bash
B=https://uzmbxh.sotbbublib.vip
# 写入端点（核心）：返回业务参数校验而非 401/403 = 无鉴权
curl -sk --noproxy '*' -X POST "$B/dcserv/api/detectionConf/update" -H 'Content-Type: application/json' --data '{}'
# → {"data":null,"code":1003,"msg":"conf must not be null"}

# 埋点匿名上报
curl -sk --noproxy '*' -X POST "$B/dcserv/api/eventTracking/batchReport.json" -H 'Content-Type: application/json' \
  --data '[{"event":"landing_page_view","app_id":"JHA-056","landing_page_id":"B","channel":"","uid":0,"sid":"x","client_ts":1760000000,"device":"PC","device_id":"x"}]'
# → {"data":null,"code":0,"msg":"success"}

# 数据端点（返回 AES-GCM 密文）
curl -sk --noproxy '*' -X POST "$B/dcserv/api/user/ltv/getLtvTrend" -H 'Content-Type: application/json' \
  --data '{"startDate":"2026-11-01","endDate":"2026-11-13","viewType":"newUserCnt"}'
# → 200 长 base64 密文
```

# 判据
- detectionConf/update 空 body 返回 code:1003 "conf must not be null"：业务层参数校验，证明写入端点无鉴权层
- batchReport.json / report.json 返回 code:0 success
- exportSettlementDetail 返回 code:1001 "startTime不能为空"
- getLtvTrend 带 viewType 返回更长密文（viewType 为必填维度，合法值 newUserCnt/day0PayAmount/.../day30Ltv）

# 失败常见原因
- 走代理：加 --noproxy '*'
- GET 打 POST 端点：返回 code:1005 method not supported
- 空 body：code:1001/1003 参数错误，需按 api-docs schema 补字段
- 响应是 base64 密文而非 JSON：这是 AES-GCM 信封（无鉴权拦截的正常业务响应），密钥需从 APK/assets 提取