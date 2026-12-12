# 自研桥接 API /v1/bridge/records：分页 page 参数 → PostgreSQL 原生错误逐字回显

## 一句话
未认证即可读取订单列表的 `/v1/bridge/records`，把 `page`/`limit` 参与分页计算后作为 **bigint 参数**交给 PostgreSQL；`page` 取极端值时未经捕获的数据库原始错误被应用 JSON 信封逐字返回（HTTP 仍 200）。这既暴露了后端数据库类型与分页实现细节，也顺带证明**该面不是 SQL 注入**（参数化绑定），未泄露库名/表名/凭据。

## 前置条件
1. HTTPS 可达 `<TARGET>/v1/bridge/records`；**无需任何认证**（无 Cookie / Authorization / 签名）。
2. `user` 必须是格式合法的 EVM 地址，例如 `0x0065f83bF298BbbDF2BDfAFBc52C42eCba341776`。随便填字符串会在参数校验层提前返回，看不到 DB 报错 → 假阴性。
3. 该接口是「HTTP 200 + 业务码」风格：**判错看 body 的 `code` / `msg`，不要只看状态码**。
4. 本机有 HTTP 代理时优先 `--noproxy '*'` 或 `requests(trust_env=False)`，避免代理页污染结论。

## 复现步骤

### 0) 基线（必做）
```bash
T=https://<TARGET>
A=0x0065f83bF298BbbDF2BDfAFBc52C42eCba341776
curl -sS -A "$ARTEX_UA" "$T/v1/bridge/records?user=$A&page=1&limit=20"
```
期望：
```json
{"code":0,"msg":"","data":{"list":[...20 条...],"page":1,"limit":20,"total":28,"hasMore":true}}
```
基线的作用：证明接口匿名可达、参数确实被业务消费（`total` 稳定、`page` 生效），后面两条报错才能归因到分页计算而不是「参数被忽略」。

### 1) page 溢出 → bigint 越界
```bash
curl -sS -A "$ARTEX_UA" "$T/v1/bridge/records?user=$A&page=5000000000000000000&limit=20"
```
期望：
```json
{"code":-1,"msg":"value \"100000000000000000000\" is out of range for type bigint","data":null}
```
`100000000000000000000` = `(page-1)*limit`，即分页偏移量被作为 bigint 参数绑定。该数值是判断「参数确实进入 SQL 层」的铁证。

### 2) 科学计数法入参 → invalid input syntax
```bash
curl -sS -A "$ARTEX_UA" "$T/v1/bridge/records?user=$A&page=9999999999999999999999&limit=20"
```
期望：
```json
{"code":-1,"msg":"invalid input syntax for type bigint: \"2e+23\"","data":null}
```
`2e+23` 是 JS Number 对超大整数的字符串化结果 —— 说明前端/网关先做了数值换算再下传，进一步坐实「数值 → bigint 参数」路径。

## 判据（阳性）
- 基线返回 `code:0` 且带 `list` / `total`；
- 极端 `page` 返回 `code:-1`，`msg` 为 PostgreSQL 原生错误原文（`out of range for type bigint` / `invalid input syntax for type bigint`）；
- 错误随 `page` 变化而变化，其余参数不变。

## 结论与边界（照抄可用）
- 错误措辞 `value "..." is out of range for type bigint` / `invalid input syntax for type bigint` = PostgreSQL 对**参数值**做 cast，说明是参数化绑定，**不是字符串拼接**。
- 若换成拼接，通常会先出现 `syntax error at or near ...`，并可能带出半截 SQL（表名/列名）——那才是 SQL 注入方向。
- 本条实际影响：后端数据库类型指纹（PostgreSQL）+ 错误处理缺陷；**未泄露库名/表名/凭据**，不宣称可读全库。
- 定级 low：只作为指纹与信息泄露；别写成「SQL 注入」。

## 常见失败原因
1. `user` 不是合法 EVM 地址 → 校验层拦截，返回参数错误，看不到 DB 错误。
2. 只测 `page=999999999` 这类「还不至于溢出」的值 → 参数正常，无报错。bigint 上限约 9.22e18，需超过它；且注意 `(page-1)*limit` 会放大。
3. 业务层对 `page` 做了 clamp / 默认值兜底 → 永远返回第 1 页；此时先看基线 `total`/`page` 是否变化来确认参数被消费。
4. 命中 CDN/WAF 返回 HTML 拦截页 → 检查 `Content-Type` 与 body 是否 JSON，换直连或真实浏览器 UA 再试。
5. 把「HTTP 200」误判为成功 → 必须读 body 的 `code`。

## 证据位置（本次）
原始回显：`raw/rec_page_big.txt`、`raw/rec_page_negzero.txt`、`raw/confirm_pg_5e18.txt`、`summary_records.json`、`summary_extra.json`、`summary_confirm.json`（task#191 工作目录）。