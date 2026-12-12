# /check/ 路由 CORS 策略自相矛盾：实际响应固定 ACAO:* 却声明 ACAC:true

## 定位

- 入口：`/check/<任意字符串>.html`（catch-all，`/check/a/b.html` 同效；`/check/`、`/check` 本体是 nginx 404）
- 前置：仅需 iPhone UA；无需登录
- 类型：CORS 配置不一致（预检策略与实际响应互相矛盾）
- 严重度：Low（当前无敏感数据）

## 复现

`<UA>` = `Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1`

1) 真实请求，注意 ACAO 仍是 `*`：

```bash
curl -sk --compressed -D - -o /dev/null \
  -H "User-Agent: <UA>" -H "Origin: https://evil.example" \
  "https://<host>:<port>/check/abc.html"
```

实际响应头：

```http
HTTP/2 200
server: nginx
content-type: text/html; charset=utf-8
vary: Accept-Encoding
access-control-allow-credentials: true
access-control-max-age: 1800
access-control-allow-methods: GET, POST, PATCH, PUT, DELETE, OPTIONS
access-control-allow-headers: Authorization, Content-Type, If-Match, If-Modified-Since, If-None-Match, If-Unmodified-Since, X-CSRF-TOKEN, X-Requested-With
access-control-allow-origin: *
cache-control: no-store, no-cache, must-revalidate, max-age=0

1
```

2) 预检，同一 Origin 被精确反射，且无 `Vary: Origin`：

```bash
curl -sk --compressed -X OPTIONS -D - -o /dev/null \
  -H "User-Agent: <UA>" -H "Origin: https://evil.example" \
  -H "Access-Control-Request-Method: POST" \
  -H "Access-Control-Request-Headers: content-type" \
  "https://<host>:<port>/check/abc.html"
```

```http
HTTP/2 204
server: nginx
allow: GET, POST, PUT, DELETE
access-control-allow-credentials: true
access-control-max-age: 1800
access-control-allow-methods: GET, POST, PATCH, PUT, DELETE, OPTIONS
access-control-allow-headers: Authorization, Content-Type, If-Match, If-Modified-Since, If-None-Match, If-Unmodified-Since, X-CSRF-TOKEN, X-Requested-With
access-control-allow-origin: https://evil.example
```

3) 对照：不带 Origin 的基线响应头与带 Origin 时逐字节一致 → `*` 是写死的，不是"仅在无 Origin 时返回"。

## 判据

- OPTIONS 侧：`ACAO` = 请求 Origin（反射）、`ACAC: true`、宽方法表 → 形式上允许任意源带凭据跨域读；
- 实际响应侧：`ACAO: *` + `ACAC: true` → 按 Fetch 规范 `*` 不满足带凭据模式的源匹配，浏览器丢弃响应体。

结果：预检 204 通过，真实请求被浏览器判 CORS 失败 → `fetch(..., {credentials:'include'})` reject，body 读不到；排查时极易误判成网络抖动或前端 bug。

## 影响与定级

- 当前 body 恒为 `1`（`POST`/`PUT` 空体回 `abcabc`），无数据可读，故 Low；
- 风险在扩展性：若该路由（或同风格头的 `/feedback/*`、`/topic/*`、`/theme/*`）今后返回登录态/站点配置/开关，跨域带凭据读取直接失效；
- 安全语义含混：有人会把"任意源可带凭据"当保护，实际是无白名单控制（`ACAO` 由服务端写死，不随 Origin 校验收敛）。

## 常见失败原因

- 桌面 UA 全站 403 → 误认为 CORS 被拦；
- 只发 OPTIONS 就判"任意源可带凭据读"→ 漏掉实际响应这一半，把 Low 报成 High；
- 只发 GET 见 `*` 就判"通配+凭据"未注意预检反射 → 结论方向反了；
- 忘记做"不带 Origin"的基线，把矛盾当成单次异常。