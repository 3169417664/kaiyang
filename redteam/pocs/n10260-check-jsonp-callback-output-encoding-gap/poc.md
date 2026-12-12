# n10260.com:80 `/check` JSONP callback 未编码原样拼接（输出编码缺口）

> 定级 low。已坐实的是**输出编码缺口**，不是可利用 XSS —— 见 §6。

## 1. 前置条件

- 目标只开放 80：443 在该目标所有出口均不可达（TCP 不通），只能走 `http://`。
- **必须带真实 vhost 头** `Host: n10260.com`。`Host: localhost` / `Host: 127.0.0.1` 会被前端 nginx 直接挡回 403，正文含：
  `msg: 127.0.0.1:80 is ban`
- 全程只读 GET，单发，两次间隔 ≥1.6s（handler 有弱限流/上游有超时保护，密集请求会掉到 502）。
- 代理层不影响结论（已用两套独立出口逐字复现），但建议固定一条出口，避免源 IP 切换导致 502。

## 2. 基线（先打，否则无法区分"端点本来就这样"和"注入生效"）

```bash
curl -s -H 'Host: n10260.com' -D - 'http://95.40.142.5/check?callback=OK'
```

```
HTTP/1.1 200 OK
Content-Length: 18
Content-Type: application/octet-stream
Content-Type: application/javascript
Server: openresty

OK({"code":"ok"});
```

要点：

- 响应体 = `<callback 值> + ({"code":"ok"});`，callback 值**没有引号包裹**。
- `Content-Type` 出现两段，第二段是 `application/javascript` —— 说明上游 handler 自己设了 JS 类型，前端 nginx 又补了一段。
- 无 `X-Amz-*`、无 `x-request-id`、无 CORS、无 CSP。

## 3. 注入回显（单变量，只改 callback）

```bash
curl -s -H 'Host: n10260.com' 'http://95.40.142.5/check?callback=alert(1)'
# 200 / 24B  →  alert(1)({"code":"ok"});

curl -s -H 'Host: n10260.com' 'http://95.40.142.5/check?callback=a;alert(1)//'
# 200 / 28B  →  a;alert(1)//({"code":"ok"});

curl -s -H 'Host: n10260.com' 'http://95.40.142.5/check?callback=zz_NX_7741'
# 200 / 26B  →  zz_NX_7741({"code":"ok"});
```

三条一起看说明的事：

1. `(` `)` 不被过滤 → 可构造函数调用表达式，不只是替换函数名；
2. `;` 与 `//` 原样保留 → 可截断后面的 JSON 语句，写出任意 JS 语句序列；
3. 随机标识符原样回显 → 不是固定返回值，也没有标识符白名单。

## 4. 参数名归因（证明消费的就是 `callback`）

`callback` / `cb` / `jsonp` / `name` / `func` / `jsonCallback` 六个参数名逐一测试：
**仅 `callback` 影响响应**，其余一律返回 16B 的 `({"code":"ok"});`。

## 5. 路径与 vhost 归属

- **前缀型 location**：`/check`、`/check/`、`/checkx`、`/checkabc`、`/check_1`、`/checkZZ`、`/check/1`、`/check.json` → 全部 200 / 18B 同一 JSONP。
- `/check-1` → 502；`/Check`（大写）→ 404 openresty / 150B。
- **对照**：同一 IP 上另一 vhost 的同名路径 `GET /check?callback=OK` 只回 `200 / 2B / text/plain`，正文 `OK`。
  ⇒ 两套独立服务，JSONP 拼接只存在于本条对应的那套 vhost，**归属明确、不是公共组件行为**，别把结论扩散到对照组 vhost。

## 6. 判据 / 证伪 / 为什么只有 low

**成立判据（三条同时满足）**

1. `callback` 值出现在 JSON 字面量之前，且**无引号包裹、无 JS 转义、无标识符白名单**；
2. 分号、括号、`//` 等语句级字符原样保留在响应体中；
3. 该响应 `Content-Type` 是 `application/javascript`（JSONP 语义），而非 `application/json`。

**证伪条件**：若 callback 被引号包裹或做了 JS/Unicode 转义（如 `\"alert\"`、`\u0028`），或 CT 为 `application/json`，则「JSONP 回调注入」不成立。

**为什么是 low 而不是 medium/high**

- 已坐实的只有"输出编码缺口"这一层：值未经 JS 安全化就进入响应体。
- **未坐实可利用性**：没有找到以 `<script src="/check?callback=...">` 形式消费且 callback 可被验证者控制的页面/前端 bundle；
  目标 443 全出口不可达、80 端口除 `/check` 外全 301/502，取不到前端代码，无法验证消费点。
- 浏览器直接导航该 URL 只是显示源码，不执行。
- 升级路径：只有拿到"callback 可控的 `<script src>` 消费点"（或同源页面把该端点当 JSONP 数据源且参数来自 URL/第三方），才能升级为 XSS。

## 7. 失败模式与常见坑

| 现象 | 原因 |
|---|---|
| 403，正文 `msg: 127.0.0.1:80 is ban` | `Host` 头缺失或写成了 localhost / 127.0.0.1 |
| 502 + 0 字节，耗时 5.30~5.38s | callback 过长（实测长度 120）或附带多余参数（`&t=1`、`&callback2=x`、`%0a`）。3/3 稳定复现，**属上游异常，不是 WAF 伪造，不要当拦截结论** |
| 443 连接失败 / 超时 | 该目标 443 在所有出口均不可达，只能打 80 |
| 连续请求开始回 502 | 间隔 <1.6s，放慢重试；别重试放大 |
| `curl: (6) Could not resolve host` | 直接用 IP + `Host` 头，不要依赖 DNS 解析到该 vhost |

## 8. 后续可做的（若闭环需要）

1. 80 端口做路径发现，找前端静态资源（`.js` / `.html`），grep `check?callback`、`jsonp`、`script src`，确认是否存在可控消费点；
2. 若能取到前端 bundle，搜索 `callback` 参数来源是否读 `location.search` / `postMessage` / 第三方传参；
3. 确认后再把本条升级为 XSS 并重定级；否则维持 low，仅作为"该端点输出未编码"的技术事实保留。

## 9. 本次执行边界

- 全程只读 GET，无任何写操作、无并发、无放大。
- 未调用任何业务接口（充值/回调/账变），本条与"伪造入金"主线无因果，只是主线侦察中顺手坐实的一个端点质量问题。