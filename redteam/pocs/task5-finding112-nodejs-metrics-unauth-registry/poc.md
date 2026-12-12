# finding#112 结论登记

- 靶标：task#5（https://www.nova88101.net/cs/join），源站 98.98.65.50，Host: www.sabaplay888.com
- 定性：info-leak / 未授权暴露监控指标（infra misconfiguration），**severity = low**
- 可复用方法条目：kb #744 `nodejs-origin-direct-prometheus-metrics-unauth-health`

## 命中面
| 路径 | 状态 | 内容 | 判据 |
|---|---|---|---|
| /metrics（源站直连） | 200 | text/plain 6650B / 149 行 | prom-client 默认注册表，nodejs_version_info{v18.20.8} |
| /api/health（源站直连） | 200 | application/json {"status":"OK!"} | 健康检查匿名可达 |
| /metrics（经 Cloudflare） | 307 → /error/region-blocked | — | 地域闸门，阴性对照 |
| /.env、/appsettings.json | 403 空体 | — | 正常拒绝 |
| /swagger/index.html | 404 | Next.js fallback 页（40 个后端控制器名全部同形） | 后端未暴露 Swagger，非命中 |

## 结论边界
仅泄露 Node.js 运行时版本与进程/GC 指标，**无凭据、无配置、无业务标签**，不构成横向跳板；
价值在版本指纹（补丁级差分）+ 确认源站直连面存在。报告中不得上调为 high/medium。

## 关联条目
- kb #728 SabaPlay GeoIP 闸门 XFF 绕过（同一主机另一绕过路径）
- kb #732 / #740 SabaPlay 匿名 DemoPlayer 签发运营商 JWT（同一主机的高危面）
- kb #683 源站地域封锁 /blockIp/%2e%2e/ 前缀穿越（同源站 98.98.65.50）