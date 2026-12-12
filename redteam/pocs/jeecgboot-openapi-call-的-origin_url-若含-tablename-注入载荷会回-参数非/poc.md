# 负面：openapi/call 的 origin_url tableName 注入不可利用

## 结论
即使 open_api 表里存在 `origin_url=...?tableName=sys_user%20where%201%3D1` 的行、且该行绑定的 AK/SK 可读可签，
也无法把它变成 SQL 注入：
- 该载荷被内部端点回 `{"code":500,"message":"参数非法"}`（同 AK 的合法行 `tableName=ad_log_202611` 回 200/`result:[]`，证明通道本身工作）；
- 外层请求的 query / `?json=` / POST body 都不会追加或覆盖 origin_url（`?pageNo=abc` 亦不报错、回显逐字节不变）；
- path 变量做 `' AND '1'='1` vs `'1'='2` 无差分（均 500，body 只回显原 path），查表参数化。

## 触发命令
```
TS=$(date +%s%3N); SIG=$(printf '%s' "$AK$SK$TS" | md5sum | cut -d' ' -f1)
curl -s "http://HOST/jeecgboot/openapi/call/zz38939j2" -H "appkey: $AK" -H "timestamp: $TS" -H "signature: $SIG"
# → {"code":500,"message":"参数非法","result":null,"success":false}
```

## 若要继续升级
需先获得 open_api 表的行写权限（/openapi/add 当前 401），再把 origin_url 指向
`/advert/callback/createTable`、`/deleteTable`（GET + tableName，DDL，无 open_api 绑定行）或 `/actuator/env`、`/sys/dataSource/list`（均无 permission 绑定）。