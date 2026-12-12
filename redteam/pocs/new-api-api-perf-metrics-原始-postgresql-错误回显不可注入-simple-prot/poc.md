## 判据（复现即可排除）
1) 基线：GET /api/perf-metrics?model=<合法模型>&hours=24 → 200 真实数据。
2) 错误回显：model=%00 → 500 {"message":"ERROR: invalid message format (SQLSTATE 08P01)"}；model=abc%FF 或 group=%FF → 500 22021。
3) 注入阴性：model=' AND 1=CAST((SELECT version()) AS int)-- → 200 且原样回显；model=';SELECT pg_sleep(4);-- 、group 同载荷 → 无延时；recent_model 同载荷 → 200 正常聚合。
4) 转义指纹：model=\ → 回显 "\\\\"（JSON，实际两个反斜杠）→ 客户端把反斜杠加倍，证明非服务端绑定而是 simple protocol 内联 + SanitizeSQL。
5) 协议走私阴性：payload = \x00 + 'Q' + int32(4+len(sql)+1) + sql + \x00（sql=SELECT pg_sleep(8) / SELECT 1/0）→ 均 500/08P01 且 1.0~2.3s，无延时、无 division by zero → pq_getmsgend 将整条 Query 消息（含伪造字节）丢弃。
6) 编码绕过阴性：\x81\x5c\x27（SJIS 0x5C 思路）→ 500 22021，UTF8 校验先拒绝。
7) hours 不进 SQL：hours=24%00 → 200 正常；超长/负数被 queryWindow 归一（<=0→24，min(hours,720)）。

## 真实影响
仅信息泄露：匿名泄露后端为 PostgreSQL、错误未脱敏、SQLSTATE 与编码名。无 SQLi/堆叠/协议走私/数据读取/RCE，不能作为立足点。

## 源码位置（QuantumNous/new-api）
- controller/perf_metrics.go：err.Error() 直出 500 响应体（根因，应统一泛化文案）
- model/perf_metric.go:51 GetPerfMetrics：Where("model_name = ? AND bucket_ts >= ? AND bucket_ts <= ?", ...)
- router/api-router.go:39-44：perf-metrics 组仅 HeaderNavModulePublicOrUserAuth("pricing")
- go.mod: github.com/jackc/pgx/v5 v5.9.2