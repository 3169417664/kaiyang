# 匿名畸形输入触发 500：Laravel 生产模式无调试信息泄露（判否）

> 结论先行：**500 是真的，泄露是没有的**。这条路线在 APP_DEBUG=false 的 Laravel 上到通用错误页就断了，不要再用 fuzz 幻想把 500 变成栈回溯。

## 1. 触发点一：搜索接口非法 UTF-8

```http
GET /en/support/search?q=%ff HTTP/2
Host: <target>
Accept: application/json
```
```http
HTTP/2 500
content-type: application/json
set-cookie: XSRF-TOKEN=...; <app>_session=...
x-ratelimit-limit: 30

{"message": "Server Error"}
```
（33 字节）

对照：
- `?q=hello` → `200 {"query":"hello","results":[]}`
- `?q=%e4%bd%a0`（合法 UTF-8 中文）→ `200`
⇒ 只有**非法 UTF-8 字节序列**才触发；异常发生在把入参回显/编码进 JSON 的阶段（JsonException 未被捕获）。

换成 HTML 分支取错误页：
```http
GET /en/support/search?q=%ff HTTP/2
Host: <target>
Accept: text/html
```
```http
HTTP/2 500
content-type: text/html; charset=utf-8
content-length: 6592

<title>Server Error</title>
```
对该 6592B 页面执行：
```bash
grep -oiE 'ignition|whoops|laravel|vendor/|/var/www|trace|app_key' err.html | sort -u
```
→ **0 命中**。

## 2. 触发点二：隐式路由模型绑定 BIGINT 越界

```http
GET /download/post-attachment/9223372036854775807 HTTP/2
Host: <target>
Accept: application/json
```
```http
HTTP/2 404

{"message":"No query results for model [App\\Models\\PostAttachment] 9223372036854775807"}
```
（基线：路由命中、模型绑定正常，int64 上限内只是"查不到"）

```http
GET /download/post-attachment/9223372036854775808 HTTP/2
Host: <target>
Accept: application/json
```
```http
HTTP/2 500
content-type: application/json
x-ratelimit-limit: 10

{"message": "Server Error"}
```
`18446744073709551616` 同样 500。⇒ 超过有符号 BIGINT 后，数据库类型转换/查询抛出的异常未被捕获。

## 3. 复测：为什么判定"无利用面"

| 尝试 | 结果 |
|---|---|
| `X-Inertia: true` 下的 500 | 仍是同一 6592B 生产页，无 JSON trace |
| `X-Requested-With: XMLHttpRequest` | 仍是同一 `{"message":"Server Error"}` |
| 响应头找 `sentry-trace` / `X-Request-Id` | 无 |
| `/_ignition/health-check`、`/_debugbar/open`、`/telescope/requests` | 全部 404 |
| `.env` 直取 | 不可达 |
| id 段注入口径（`1%20or%201=1`） | 与普通 id 走同一处理路径，无结果差异 |

## 4. 影响

- 零认证、零 Cookie/CSRF，可被脚本批量触发 500，属接口健壮性/可用性缺陷。
- 若站点接入错误上报（如 Sentry），持续触发会消耗错误事件配额与日志容量；注意响应头未见 `sentry-trace`，此点无法从外部证实，按"可能"计。
- **不能**升级为配置泄露、SQL 注入、鉴权绕过或会话获取。

## 5. 证伪条件（出现任一项则本判否不成立）

- 任一 500 响应出现 Ignition/Whoops 页、trace 数组、绝对路径或 APP_KEY；
- 畸形 `q` / 溢出 `id` 能造成查询结果差异、绕过中间件或读到跨用户数据。

## 6. 修复建议（转交厂商口径）

1. `q` 参数做 UTF-8 合法性校验（`mb_check_encoding` / Validator），非法输入返回 422 而非抛异常。
2. 路由 `{id}` 加 `whereNumber` + 范围约束，或在进入 ORM 前做 int64 校验。
3. 全局异常处理器对 `JsonException`、`ValueError/TypeError` 做降级（返回 4xx）。
4. `APP_DEBUG` 保持 false；错误上报侧做采样/去重限流，防异常风暴。