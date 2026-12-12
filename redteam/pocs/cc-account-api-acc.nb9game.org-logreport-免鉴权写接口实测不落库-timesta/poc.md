## 判据与实测

入口：`POST https://acc.nb9game.org/api/logReport/<route>?sign=d41d8cd98f00b204e9800998ecf8427e`，无 token/Cookie。
body 的 sign = md5(按 key 升序 `k=urlencode(v)` 以 `&` 连接)。

### 1) 完整 SQL 回显（唯一增量价值）
clientMiniEventReport 500 页含：

```
SQL: insert into `client_mini_event_log_20261105`
(`event`,`event_type`,`create_time`,`uid`,`device_id`,`pkg`,`version`,`content`)
values (...)
#6 /cc-account-api/app/logic/ClientMiniEventLogic.php(73)
#7 ClientMiniEventLogic.php(59) addLog()
#8 /cc-account-api/app/controller/LogReportController.php(360) pushData()
```

### 2) timestamp 语义（毫秒/1000）
- 1793849900000 → 20261105；1793793600000 → 20261104；1793534400000 → 20261101
- "abc" → TypeError Unsupported operand types: string / int @ ClientMiniEventLogic.php:53
- -1793793600000 → 19130227；999999999999999 → 336580927
表名只接受整数派生，注入不成立。

### 3) 按日表整体缺失
2020-01-01 / 2025-06-01 / 2025-11-05 / 2026-06-01 / 2026-10-01 / 2026-11-01 / 2026-11-04 / 2026-11-05 全部 `42S02 Table 'cc-account-center.client_mini_event_log_<date>' doesn't exist`，零次成功插入。

### 4) 值参数绑定
uid/device_id/pkg/version/event/channel/content=A'B、event_type=1'、create_time=1 全部仍 42S02，无 42000。

### 5) 同族路由状态
clientReport / fcmToken → `{"code":0,"msg":"report.close"}`；commonReport → 固定 46B saveSucc（数组/2MB 一致）；apkUp → code400 param_miss；index/apkDownload/getList/list/log/report/upload/save/add/push → 31B code100（不存在）；agentServ 仅枚举 pbType=ApkTransferClickUpdate。

### 6) 结论
未授权可达写入控制器属实；SQLi、文件写、上传、回读、反序列化面均未出现；写入不落库。不能作为后台/服务器权限入口。