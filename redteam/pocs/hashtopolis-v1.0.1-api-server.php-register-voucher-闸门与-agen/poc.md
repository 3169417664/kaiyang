# 结论（已实测证否）
`/api/server.php` 19 个 action 的免鉴权面只有：
- `testConnection` → `{"action":"testConnection","response":"SUCCESS"}`
- `register` → 必须先命中库中 voucher，否则 `Provided voucher does not exist.`

其余 17 个 action（updateInformation/login/checkClientVersion/downloadBinary/clientError/getFile/getHashlist/getTask/getChunk/sendKeyspace/sendBenchmark/sendProgress/getFileStatus/getHealthCheck/sendHealthCheck/getFound/deregister）无 token 一律 `{"response":"ERROR","message":"Invalid token!"}`。

# 关键判据
- register 字段校验：缺 `voucher` 或 null → `Invalid registering query!`（未进 SQL）。
- register 类型混淆：`voucher={}` → `SQLSTATE[08P01] ... bind message supplies 0 parameters ... "pdo_stmt_00000002" requires 1`；`voucher=["a","b"]` → `SQLSTATE[HY093] Invalid parameter number`；单元素 `["x"]`/字符串/0/true → 正常绑定（`does not exist`）⇒ 参数化，无 SQLi。
- token 中间件先做类型校验：`token={}` → `{"action":"INV","message":"Invalid query!"}`，不会进入 SQL 层。
- token SQLi 串（`' OR '1'='1` / `x' OR 1=1--` / `" OR "1"="1` / `admin'--` / `0` / `1` / `*` / `'||'x`）在 login/getTask 上全部 `Invalid token!`，无差异。

# 剩余可行路线
拿到有效 voucher 或 agent token（DB 读取 / 后台 agents 列表 / 日志泄露）之后才谈得上 agent 动作面；否则该端点只值一条 PostgreSQL 指纹。