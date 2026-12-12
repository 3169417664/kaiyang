# apidocument.adcs02.top 匿名 ssp-advertise-server OpenAPI 文档

## 复现
```bash
curl -sk https://apidocument.adcs02.top/v3/api-docs/swagger-config          # 200/1099B，5 服务清单
curl -sk https://apidocument.adcs02.top/admin-api/ssp-advertise/v3/api-docs # 200/28537B 明文 JSON
# 源站同份：--resolve apidocument.adcs02.top:443:18.138.108.53 → 200/28537B，sha256 一致
```

## 文档事实
- openapi 3.1.0；servers=[{"url":"http://172.31.41.66:9011"}]；security=null，components.securitySchemes={}
- paths=28 全 POST：/websiteBilling/{charge,charge-for-kafka}、/ssp/cpdTransfer/{transfer,refund,recharge}、
  /ssp/cpdDailyBilling/execute、/ssp/rechargeLedgerSync/execute、/ssp/trafficDailyStat/execute、
  /ssp/incomeDailyStat/execute、/ssp/financeDailyStat/execute、/ssp/customReportDailySummary/execute、
  /ssp/sdkBillingSummaryMonitor/{noNeed,noCharge/recent,finalFailed,finalFailed/recover,dimensionCache/reload,
  dimensionCache/reloadByAdGroup,dimensionCache/health,badMessage/replay,badMessage/recent,backlog}、
  /ssp/sdkBillingCompensation/execute、/ssp/data-center/{app-date/list,ad-stat/list}、
  /ssp/consumeDetail/pageTest、/ssp/advertiserHomeRpcTest/{topRank,overview,incomeTrend}

## 门控判据（阴性）
- POST /admin-api/ssp-advertise/ssp/cpdTransfer/transfer  body {} → 200/31B {"code":10,"msg":"非法token"}
- 其余 7 条代表端点同 31B；GET 打 POST-only 路径也 31B（token 门先于方法匹配）
- /admin-api/ssp-advertise/sync/zzrand → 31B（无 sync 前缀白名单，对比根级 /advertise/sync/**）
- /admin-api/ssp-advertise/v3/api-docs/swagger-config → 31B（仅精确 /v3/api-docs 后缀放行）
- 根级 /ssp-advertise/**、/ssp/**、/websiteBilling/** → Spring 原生 404（未挂载）
- adadmin.adcs02.top 同路径 → 前端 SPA HTML 4745B / POST → nginx 405

## 用途
取得任一 ssp 管理端 token（见 /ssp/tg-notify 族泄露）后，按本 schema 精确构造资金写请求。