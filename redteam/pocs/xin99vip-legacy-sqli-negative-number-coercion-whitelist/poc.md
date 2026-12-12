# legacy 面注入阴性记录（别再在这批参数上打经典注入）

2026-11-03 task#12 对 legacy 只读面 4 个放行 action（含 /internal/admin/v1/legacy/member/info/page）的全部参数做注入矩阵测试：布尔 / 时间 / 类型混淆 / 原型污染，均带阳性对照，结果全阴性。

## 已证否路线
1. **数值参数（page/size 等）注入 —— 阴性**。根因：服务端一律先 JS `Number()` 强转再拼进 LIMIT/OFFSET，落进 SQL 的已是纯数值字面量，携带不了 payload（传 1.5/1e300 只触发语法错误回显，见 info-leak 条目 xin99vip-legacy-sql-error-echo-error-based-probe）。
2. **字符串参数（keyWord 等）注入 —— 阴性**。根因：全部转义/参数绑定（`probe' OR '1'='1` 正常返回空列表 total=0，无报错、无布尔差）。
3. **排序字段（field）注入 —— 阴性**。根因：白名单校验。
4. **类型混淆/原型污染（`{"toString":1}` 等）—— 阴性**。只触发 JS 异常回显 `Cannot convert object to primitive value`，不产生注入点。

## 阴性确认方法（判据）
同一参数分别传 `1 / 1.5 / 1e300 / '1' / {"toString":1}` 五态：
- 响应只有「正常 200」与「400 错误回显」两态；
- 且错误 message 中的值经 Number() 规范化（如回显 `5e+300` 而非原始串）；
⇒ 证明强转后再拼接，无注入面。

## 结论
这批参数不要重复尝试 UNION / 布尔 / 时间盲注；可用的只有错误回显本身当 error-based 探针（确认 DB 系别与拼接位置）。
若要继续找注入，换思路：未测的写操作 action、cms.xin99vip.com 的 CMS API 面、或找二次注入点（存储后再拼进他处 SQL）。