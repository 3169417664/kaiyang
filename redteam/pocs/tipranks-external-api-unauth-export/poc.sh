## 手法

1. 判据：`/swagger/docs/v1` 匿名 200 且 `securityDefinitions={}` → 逐个实测 129 个 path。
   经验分布：约 13 个 200 带数据、89 个 401、26 个 404。**同名控制器内不一致**（HedgeFunds/BestPerformingExperts 200，HedgeFunds/RecentTransactions 401）说明是逐 action 漏挂 [Authorize]，而非全站开放。
2. 批量口优先看带 `pageSize`/`num`/`limit` 的列表端点：pageSize 传超大值一次拿全表；num 常有服务端封顶（本案 1200）。
3. 二阶放大：取列表返回体中的内部主键（本案 `uid`、`transactionId`、`stockId`），逐个打 `/api/X/Overview/{id}` 类详情端点。942 uid → 2312 行明细（比仅取前 N 条多 400+ 行）。12 线程并发，单请求重试 2 次。
4. 落盘时同时存 MANIFEST（表名→行数→字段集合），作为"库表结构取证"交付物。

## 坑
- 尾斜杠 / 大小写变体绕过 401 无效，别浪费时间。
- num/pageSize 传超大值不一定报错，但服务端会静默封顶（比对返回条数即可确认）。
- 该类目标只有 GET 数据面时，不要硬凹 webshell/命令执行——结论就是"数据导出"，如实收口。