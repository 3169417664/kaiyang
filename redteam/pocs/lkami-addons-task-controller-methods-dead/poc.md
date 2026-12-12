# /addons/task 插件方法面实测矩阵（buy.lkami.cn，2026-11-12）

出口：国内 HTTP 代理 123.121.99.174:8888（诚实闸门 GET / → 200 / 33,501B）
请求形态：GET，空体，零凭据，无 Sign，串行 2.8s

| path | http | bytes | content-type | 正文 |
|---|---|---|---|---|
| /addons/task/index/config  | 200 | 94 | application/json | {"code":400,"msg":"插件控制器方法 addons\\task\\controller\\Index->config() 未找到"} |
| /addons/task/index/run     | 200 | 91 | application/json | ...->run() 未找到 |
| /addons/task/index/execute | 200 | 95 | application/json | ...->execute() 未找到 |
| /addons/task/index/start   | 200 | 93 | application/json | ...->start() 未找到 |
| /addons/task/index/status  | 200 | 94 | application/json | ...->status() 未找到 |
| /addons/task/index/log     | 200 | 91 | application/json | ...->log() 未找到 |
| /addons/task/index/index   | 200 | 0  | text/html; charset=utf-8, content-length: 0 | （空） |

结论：唯一存在的方法是 Index::index()，且它无任何输出（真 0B，响应带 set-cookie: lang=zh-cn + KSSID 证明 PHP 执行过）。
无「执行成功 / 任务已启动 / 任务执行中」等执行态文案；耗时 0.75~2.83s，无 8~13s 同步任务队列阻塞。
⇒ Funadmin 定时任务插件在 buy.lkami.cn 上不暴露任何可触发的任务调度方法，"定时任务 → 命令执行"路径判死。

未实测：list / info（发数预算用满）。