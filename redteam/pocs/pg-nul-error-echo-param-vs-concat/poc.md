## 现象
`GET /path?id=%00` → HTTP 200, `{"code":52,"message":"failed to query xxx: SELECT ... WHERE \"merchant_id\"='...' AND \"merchant_sub_id\"='\\u0000' LIMIT 1: pq: invalid byte sequence for encoding \"UTF8\": 0x00"}`
错误消息中 SQL 已把入参内联，且单引号被转义成 `\'`（MySQL 风格），看起来像拼接。

## 决定性判别（不需要绕 WAF）
给参数传一个**尾随反斜杠**：`id=x\`
- 若真是「反斜杠转义 + 字符串拼接」，会构造出 `'x\'`：
  - `standard_conforming_strings=off` → 关闭引号被转义，字符串未闭合 → pq 语法错误；
  - `standard_conforming_strings=on` → 反斜杠字面量，引号正常闭合，查询合法返回 0 行；
- 若实际是**参数绑定**（$1），该值只是普通字符串 → 正常返回「未找到」。
再配合 `id=x'`：
- `scs=on` + 反斜杠转义拼接 → `'x\''` 会产生未闭合串/语法错；
- 参数绑定 → 正常「未找到」。
若两种载荷都只得到业务「未找到」而无任何 pq 语法错误，即可判定为参数绑定，**不要浪费时间构造注入/绕 CF**。

## 补充判据
- 用非法 UTF-8 字节（如 `%ff`）代替 NUL 也能触发同样的错误回显，且不中断到后端解析，方便观察「构造后的 SQL」。
- 若错误里能看到 `WHERE "tenant_id"='<你的租户>'`，说明租户过滤来自 Key，query/header 覆盖（merchant_id、X-Merchant-Id 等）通常无效。
- 注意：回显里的转义只是日志/错误插值时可被用于**日志注入**，无数据面影响。

## 坑
- Cloudflare 对 `OR 1=1`、`UNION SELECT`、`;`、`--` 组合回 403（单独的 `abc--` 可能放行），容易把「WAF 拦截」误当「注入存在」。
- 数组参数（`id[]=`）会改变签名目标/绑定类型，常导致 401，不要当成阴性结论。