# ASP.NET 报错分叉判别法：真 SQL 注入 / DataTable RowFilter 表达式注入 / 引号转义 三态判定

## 背景
ASP.NET WebForms + DataGrid(accrm.ControlLib) 类站点，表单搜索参数「加单引号出数据库报错、不加正常」≠ 可利用 SQL 注入。三类混杂：①参数拼进 SQL（真注入）；②参数拼进 DataView.RowFilter/DataTable.Select（ADO.NET 内存表达式，无库读）；③参数被 Replace("'","''") 转义或参数化后仍因值非法报类型转换错（假注入）。

## 判据（按异常前缀 + 结构变化，一次一发）
1. **异常前缀定性**：
   - `System.Data.EvaluateException`（如「表达式包含未定义的函数调用 db_name()」）或 `System.Data.SyntaxErrorException`（如「“Mod”运算符前缺少操作数」「“'%'”运算符后缺少操作数」）→ **RowFilter 内存表达式注入**。注意 RowFilter 不支持 `--` 注释（减号被当运算符）、无 UNION/子查询/库函数，只能过滤当前 DataTable，页面本来就渲染这些数据 → 无利用增量。栈特征：异常发生在 DataGrid 分页/绑定阶段（DataTable 已建立=SQL 已安全执行完）。
   - `System.Data.OleDb.OleDbException`/`SqlException` → 进了 SQL，继续第 2 步判裸拼。
2. **裸拼判别（关键一步）**：payload 用 `值' and 1=1--`：
   - 返回正常结果页（恒真+注释闭合）→ 裸拼接成立，继续 UNION/CONVERT 取数（convert(int,'ZZ'+(子查询)+'ZZ') 报错带值）。
   - 仍报与「值加引号」相同的那条类型转换错（如 0x80040E07 nvarchar→smalldatetime）→ 引号被转义/参数化，该参数死路，别硬打。三引号 `值'''` 变体可交叉确认。
3. **表单其它参数逐一过 1-2 判据**，别只测上报里点名的参数（本例 LogType 三变体全无异常=不进 SQL）。
4. **注入死路后回看鉴权**：这类报表页常见鉴权缺失——匿名 GET 页面 500 但异常页仍带 __VIEWSTATE，用它 POST __EVENTTARGET=Search 照常出数据/出分页（本例由此坐实免登录读全量登录日志，比注入更有价值）。

## 坑
- 中文版 SQL Server 的 System.Data 报错文案（Mod 运算符/操作数）与 OleDb 报错（0x80040E07/0x80040E14）风格极易混淆，**必须看异常类名前缀而不是看中文文案**。
- `__VIEWSTATE` 在 PageErr/YSOD 页里也存在（aspNetHidden div），可解析复用；Base64 里 innerhtml 段含异常全文，可直接解码取证。
