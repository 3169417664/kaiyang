# 用 Druid 计数 oracle 反证「零凭据 SQL 注入」假阳性（Spring 路径变量强类型绑定）

## 0. 适用场景
有人（或历史 finding）声称某匿名接口 `/<ctx>/<resource>/{id}` 存在 SQL 注入，依据是「带引号返回 500 / 系统异常」。
若该站同时暴露了 Druid StatViewServlet，可**在不改目标任何数据**的前提下，用服务端自己的 JDBC 计数器把这个判断做死：
注入是否真的进了 JDBC 层，Druid 知道。

## 1. 前置：取得 Druid 只读观测会话
```bash
H='https://<HOST>'; D="$H/prod-api/druid"
curl -sk --noproxy '*' -c druid.jar -X POST "$D/submitLogin" \
  --data-urlencode 'loginUsername=admin' --data-urlencode 'loginPassword=123456'
# 命中：200 / 7B "success" + Set-Cookie: JSESSIONID=...；失败：200 / 5B "error"
# 未登录访问 basic.json 应 302 → /druid/login.html（Location 即真实 context path，不要硬拼前缀）
```
只做默认/常见口令点验证，命中即停；全程只读 GET，**不要碰 reset-all.json 等会改统计的写面**。

## 2. 判据一：按 URI 归因（决定性，免疫并发串台）
```bash
curl -sk --noproxy '*' -b druid.jar "$D/weburi.json" -o weburi.json
python3 - <<'PY'
import json
d=json.load(open('weburi.json'))['Content']
for r in d:
    if '/notice/list/' in r['URI']:
        print(r['URI'], 'req=',r['RequestCount'], 'jdbcExec=',r['JdbcExecuteCount'],
              'fetch=',r['JdbcFetchRowCount'], 'err=',r['JdbcExecuteErrorCount'])
PY
```
判读（实测样例）：
- `/notice/list/2'` → RequestCount=24，**JdbcExecuteCount=0**、JdbcFetchRowCount=0、JdbcExecuteErrorCount=0
- 同批 2%23 / 2%20--%20 / 2)or(1=1 / (select 1) / 0x10 / abc 全 0
- 而 `/notice/list/2` JdbcExec=19272、`/3`=16904、`/5`=20365；`2.0` / `02` / `2e0` / `0x1p3` / `1f` / `NaN` / `Infinity` / `1e309` / `9223372036854775808` 也全部 JdbcExec+1

⇒ 只有能被解析成数值的形态才触库；带非数值字符的形态**一次 JDBC 都没发**。Web 层 500 与数据库层无关。

## 3. 判据二：单请求全量 SQL 快照差分 ×3
```bash
curl -sk --noproxy '*' -b druid.jar "$D/sql.json" -o before.json
curl -sk --noproxy '*' "$H/<ctx>/notice/list/2%27" -o r.body -D r.hdr   # 200 / 54B 系统异常
sleep 1.2
curl -sk --noproxy '*' -b druid.jar "$D/sql.json" -o after.json
# 比对：新增 SQL ID、目标表相关语句的 ErrorCount、SQL 文本中是否出现单引号
```
实测：三次复投全量差分**无新增 SQL ID**；与目标表相关的六条语句 ErrorCount 恒 0；**任何 SQL 文本中都不出现单引号**。
⇒ 既非「拼接后报错」，也非「执行了但不回显」。

## 4. 判据三（关键）：正对照证明 Druid 错误计数是实时的
没有这一步，你无法区分「真的没执行」和「Druid 采样漏了」。构造一发**必然**在 SQL 层报错的请求：
```
GET /<ctx>/finance/list      （带一个有效低权 JWT）
→ 200 / 54B 系统异常
→ Druid sql-XX「SELECT * FROM finance a WHERE a.status=? ORDER BY sort_num ASC」
  ExecuteCount 与 ErrorCount 三次各 +1（1:1），LastError=Unknown column 'sort_num' in 'order clause'
```
⇒ 该 Druid 对 SQL 层语法错误为**实时逐条计数**。既然如此，第 3 步的零增量就只能解释为「未执行」。

## 5. 判据四：载荷无关性（排除「文案相同但 SQL 不同」）
```
/notice/list/2'            → 200 / 54B
/notice/list/2abc          → 200 / 54B
/notice/list/9abc          → 200 / 54B
/notice/list/2%20AND%201=1 → 200 / 54B
```
四者逐字节相同；而合法值 `/notice/list/2` → 3008B（真实公告）、`/3` → 1064B、`/5` → 243B。
若值真被拼进 SQL 文本，不同类型载荷必然产生不同语法错误文本，实测不可区分。

## 6. 判据五：同族校准（同一 Controller 的强类型路径变量）
```
/notice/detail/2'  → 200 / 60B「请求参数有误，请联系管理员」，零 SQL 增量
/notice/detail/2   → 200 / 33B code:200，且 SQL「... where notice_id = ?」ExecuteCount +1
```
54B 与 60B 只是不同 handler 的全局异常映射包装差异，机理相同。

## 7. 机理结论（为什么不是「被墙」而是「原理不通」）
`/notice/list/{id}` 的唯一相关读语句是完全参数化的
`select ... from <table> WHERE notice_type = ? AND status=? order by sort_num desc`。
`{id}` 先被 Spring 按 `Long` 解析：
- 解析成功 → 作为 `?` 绑定，正常执行；
- 解析失败 → 抛 `MethodArgumentTypeMismatchException`，在 handler 分发层被全局异常处理器包成 54B，**JDBC 一次都不发**。

## 8. 证伪条件（任一成立即推翻本方法论结论）
1. 打完后 Druid 出现**含单引号的新 SQL ID**；
2. 目标表相关语句任一 `ErrorCount` +1；
3. 该参数化语句的 `LastTime` 与请求时刻对齐。
（三条实测均已反证。）

## 9. 迁移用法（这条才是可复用的部分）
任何「匿名接口 + 疑似注入 + 站点暴露 Druid」的组合，都按此五步判：
1. 取 Druid 会话 → 2. weburi 按 URI 看 `RequestCount>0 而 JdbcExecuteCount==0`（这是最强单点判据，且天然免疫并发串台）→
3. sql.json 全量快照差分 → 4. **正对照**（必做，否则结论不成立）→ 5. 载荷无关性 + 同族校准。
第 4 步缺失是这类判断最常见的翻车点：没有正对照，就无法排除「计数采样延迟」这个替代解释。