# 1win.com /mobile-gateway 预路由豁免面（unauthorized，medium）

## 0. 这是什么 / 为什么值得记

站点主路由对绝大多数路径统一 `307 → /<locale>/<path>`（SPA 主路由 + 地区落地），历史探测很容易把这种 307 当成"该路径不存在/被地区硬封"而判死。
实测证明有**少数前缀被边缘（Cloudflare → Caddy，源站 `server: Oneresty`）在路由/地区判定之前就豁免掉**，直接落到独立 upstream：

| 前缀 | 上游 | 零凭据观测 |
|---|---|---|
| `/mobile-gateway/...` | MOBILE-GATEWAY 队列分发器 | 400 DTO 校验 / 200 `queueName: MOBILE-GATEWAY` |
| `/api/mobile-gateway/...`（**小写**） | games resolve 微服务（另一套信封，非 NestJS） | 400 `{error:{...}}` / 200 `{data:"<html>..."}` |
| `/cdp/sse-gateway/...` | SSE 网关 | 401 |
| `/status`、`/configs` | 带 x-api-key 门的服务 | 403 `Invalid x-api-key header` |
| `/v3/...` | landing 服务 | 404 `unknown landing path` |

## 1. 前置条件

- 目标站点公网可达，**零账号 / 零 Cookie / 零 Authorization / 零 Token**。
- `curl --noproxy '*'` **必须**（本机或平台 mitm 代理会改写/吞掉响应，是最常见的一整轮假阴性来源）。
- 两条通道都建议跑：
  - IPv6 干净链路：`--resolve 1win.com:443:[2606:4700::6810:85e5]`（IPv4 出口若被 IP 级硬封会拿到 403/13B / `x-cut-me-mick`）
  - 源站直连：`--resolve 1win.com:443:82.198.43.15` 且 `-k`（证书不匹配），源站响应头为 `server: Oneresty`、无 `cf-ray`
- 串行 ≤1 req/s，全部只读；本条不需要任何写操作。

## 2. 判据链（按顺序跑，缺一不可）

### 步骤 0：先建立噪声基线（否则会把 SPA 兜底当命中）

```bash
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36'
R="--resolve 1win.com:443:[2606:4700::6810:85e5]"

# 基线 A：随机路径 → 307 → /fr-CI/...（SPA 主路由兜底）
curl -6 -sS --noproxy '*' -A "$UA" $R -D- "https://1win.com/zzz-nonexistent-probe/x" -o /dev/null | head -5
# 期望：HTTP/2 307，Location: /fr-CI/zzz-nonexistent-probe/x

# 基线 B：大写形态 → 同样是 307（这正是历史探测误判的关键）
curl -6 -sS --noproxy '*' -A "$UA" $R "https://1win.com/api/MOBILE-GATEWAY/games/resolve/v1" -w '\n[%{http_code}|%{size_download}]\n'
# 期望：307|58  "Redirecting to /fr-CI/api/MOBILE-GATEWAY/games/resolve/v1."
```

**判据**：凡返回 `307 + Location: /<locale>/...` 的一律是 SPA 主路由，不是 upstream；只有返回 **应用层 JSON/纯文本** 的才算命中。
**大小写是本题的核心**：`/api/MOBILE-GATEWAY/` 是 SPA，`/api/mobile-gateway/` 是真网关，二者只差大小写。

### 步骤 1：命中 1 —— 无 /api 的队列分发器（空 body 先探 DTO 契约）

```bash
curl -6 -sS --noproxy '*' -A "$UA" $R \
  -X POST -H 'Content-Type: application/json' -d '{}' \
  "https://1win.com/mobile-gateway/games/resolve/v1" \
  -w '\n[%{http_code}|%{size_download}]\n'
```

期望（400|320）：
```json
{"status":400,"data":{"status":400,"message":"ip must be a string; ipCountry must be longer than or equal to 2 characters; deviceType must be a string; requestDomain must be a string; data should not be empty","messageLangArgs":["ip","ipCountry","deviceType","requestDomain","data"],"messageLangKey":"validation.error"}}
```

价值不止"通"：它**明文吐出内部 DTO 的字段名与类型**（`ip` / `ipCountry` / `deviceType` / `requestDomain` / `data`），说明请求已越过边缘、进入业务层 class-validator。

### 步骤 2：命中 1 收口 —— 补齐 DTO → 200 且自报队列名

```bash
curl -6 -sS --noproxy '*' -A "$UA" $R \
  -X POST -H 'Content-Type: application/json' \
  -d '{"ip":"1.2.3.4","ipCountry":"US","deviceType":"android","requestDomain":"1win.com","data":{"id":"1","isDemo":false,"localeId":1}}' \
  "https://1win.com/mobile-gateway/games/resolve/v1" \
  -w '\n[%{http_code}|%{size_download}]\n'
```

期望（200|247）：
```json
{"queueName":"MOBILE-GATEWAY","data":"<html>\n          <script>\n              location.replace('https://1win.com/?error=txt.error.casino.gameIsDeleted&errorCode=715&traceId=...')\n          </script>\n      </html>"}
```

**判据**：`200` + 响应体出现 `queueName`（自报队列名）⇒ 队列分发器本体，不是前端壳。响应头带 `via: 1.1 Caddy` / `access-control-allow-origin: *`；源站直连还有 `server: Oneresty`、`x-trace-id`。

### 步骤 3：命中 2 —— 小写 /api 前缀是另一套 upstream（不同信封）

```bash
# 3a) 空参数 → 400，信封是 {error:{message,code}}，与主站 /api 的 NestJS 信封完全不同
curl -6 -sS --noproxy '*' -A "$UA" $R \
  "https://1win.com/api/mobile-gateway/games/resolve/v1" -w '\n[%{http_code}|%{size_download}]\n'
# 期望 400|180：{"error":{"message":"data.id must be longer than or equal to 1 characters; data.isDemo must be a boolean value; data.localeId must be an integer number","code":"validation.error"}}

# 3b) 补 query 参数 → 200 业务层
curl -6 -sS --noproxy '*' -A "$UA" $R \
  "https://1win.com/api/mobile-gateway/games/resolve/v1?id=1&isDemo=false&localeId=1" \
  -w '\n[%{http_code}|%{size_download}]\n'
# 期望 200|155：{"data":"<html>\n<script>\nlocation.replace('https://1win.com/?error=txt.error.unauthorized')\n</script>\n</html>"}

# 3c) 方法白名单：GET 才允许
curl -6 -sS --noproxy '*' -A "$UA" $R -X POST -H 'Content-Type: application/json' -d '{}' \
  "https://1win.com/api/mobile-gateway/games/resolve/v1" -w '\n[%{http_code}|%{size_download}]\n'
# 期望 405|18 text/plain "Method Not Allowed"
```

**判据**：`{error:{message,code}}` 这种扁平信封与站点 `/api` 的 NestJS 信封（`/api/web/v1/geo`、`/api/VERIFICATION/*` 等）不是同一套模板 ⇒ 两个独立服务被直接暴露。

### 步骤 4：同批可用的其它豁免前缀

```bash
for p in "/cdp/sse-gateway/v1/stream/events" "/status" "/configs" "/v3/" "/v3/abc" "/.well-known/security.txt"; do
  printf '%-42s ' "$p"
  curl -6 -sS --noproxy '*' -A "$UA" $R "https://1win.com$p" -o /tmp/o -w '%{http_code}|%{size_download}|%{content_type}'; echo " | $(head -c 100 /tmp/o|tr '\n' ' ')"
done
```

期望：
```
/cdp/sse-gateway/v1/stream/events   401|39 | {"status":401,"message":"Unauthorized"}
/status                             403|38 | {"message":"Invalid x-api-key header"}
/configs                            403|38 | {"message":"Invalid x-api-key header"}
/v3/                                404|21 | unknown landing path
/v3/abc                             404|18 | landing not found
/.well-known/security.txt           200|194| Policy: https://<...>/.well-known/VulnerabilityDisclosurePolicy
```
这些同样是"应用层响应"而非 307，说明同一批前缀都在豁免名单里；`/status`、`/configs` 只是缺 x-api-key，SSE 网关只是缺认证——都可继续打。

## 3. 阴性边界（说明"只有这几个前缀豁免"，也用来省时间）

以下 70+ 前缀本轮**全部 307 → /fr-CI**（SPA 主路由，无独立 upstream），不要重复试：
`/fss/`、`/fss/cdp-auth-token`、`/webim/`、`/agent/`、`/imgproxy/`、`/optimize/`、`/storage/`、`/files/`、`/internal/`、`/rpc/`、`/graphql`、`/gateway/`、`/proxy/`、`/actuator/`、`/actuator/health`、`/env`、`/debug`、`/healthz`、`/static/`、`/uploads/`、`/assets/`、`/v1/`、`/v2/`、`/health`、`/ready`、`/version`、`/api-docs`、`/swagger`、`/docs`、`/sse-gateway/`、`/queue/`、`/resolve/`、`/games/`、`/mobile/`、`/m/`、`/auth/`、`/session/`、`/user/`、`/admin/`、`/backoffice/`、`/panel/`、`/wallet/`、`/banking/`、`/kyc/`、`/bets/`、`/matches/`

方法路由绕过变体也全灭：`/mobile-gateway//games/v1`、`/mobile-gateway/./games/v1`、`/mobile-gateway/games/./v1`、`/mobile-gateway/games/v1/`、`/mobile-gateway/games%2Fv1`、`/MOBILE-GATEWAY/games/v1`（末者 403 地区硬封 SPA 页）。

## 4. 失败时的常见原因（按发生频率排序）

1. **走了代理**：不加 `--noproxy '*'` → 000 / TLS EOF / 响应被改写，全阴性。第一名。
2. **用了大写**：`/api/MOBILE-GATEWAY/...` 一定 307；必须小写 `/api/mobile-gateway/...`。历史探测 #143867 只试大写而误判"网关不在主站"。
3. **IPv4 出口被 IP 级硬封**：表现 403 + 十几字节 / `x-cut-me-mick`，不是本条失败；换 IPv6 `--resolve` 或源站直连。
4. **没补 body/query 就断言"只是 400 所以没打通"**：400 恰恰是最强的"已到应用层"证据（回吐 DTO 字段）；继续补齐到 200。
5. **把 307 当无关**：307 的 `Location: /fr-CI/...` 就是 SPA 兜底，是阴性对照，不是命中。

## 5. 影响判定（按证据分级，不要夸大）

- ✅ 已证实：匿名者可**零凭据**到达至少两套非 `/api` 的独立后端服务（MOBILE-GATEWAY 队列分发器 + 小写 `/api/mobile-gateway` games 服务），且这些前缀**绕过站点主路由的地区硬封与 openresty 路径白名单**，属预路由豁免面遗漏。
- ✅ 已证实：小写 `/api` 前缀在历史探测中**从未被测过**（只试大写），本次更正旧阴性结论。
- ⚠️ 未证明：两次 200 都只是业务错误页（`txt.error.unauthorized` / `gameIsDeleted`），**未取得任何业务数据、会话、Token 或资金数据**，因此按"非预期暴露面 / 预路由白名单遗漏"定 medium，**不**按数据泄露或越权读取定性。
- ⚠️ 未证明：`queueName` 是否可注入其它队列任务；`data` 字段是否可跨租户构造。守只读约束时停手。

**证伪条件**：若补 body 后 `/mobile-gateway/games/resolve/v1` 返回 openresty 403（约 552B）或 Caddy 404（9B `Not Found`），或 `/api/mobile-gateway/games/resolve/v1?id=1&isDemo=false&localeId=1` 返回 401/403，则本结论不成立。

## 6. 一句话复用要点

凡是"全站 307 跳 locale 前缀"的 SPA 站，别把 307 当终点：把候选前缀做**大小写双份**（`/api/XXX` vs `/api/xxx`）并对每个前缀发一发**空 body POST**——若回 `400 + 明文 DTO 字段名`，就找到了一个预路由豁免的 upstream。