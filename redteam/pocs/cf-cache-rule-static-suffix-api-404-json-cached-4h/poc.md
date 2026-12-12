# Cloudflare 缓存规则误命中 API 路径：静态后缀使 FastAPI 404 JSON 被缓存 4 小时

## 一句话结论
目标站点的 Cloudflare 缓存规则按「静态后缀」判定可缓存资源，但未排除 `/api/*` 前缀。于是把 `/api/<任意段>.css` 这类**不存在的接口路径**判成静态资源，源站返回的 FastAPI 404 JSON（带 `Cache-Control: max-age=14400`）被边缘缓存 4 小时（`cf-cache-status` MISS→HIT，Age 递增）。
影响仅限边缘缓存被常量错误页占用，**不构成 cache deception / 鉴权绕过，也不构成缓存投毒**（两条升级路径均经正/负对照排除）。

## 前置条件
- 目标前置 Cloudflare 且启用按扩展名（.css/.js/.png…）匹配的 Cache Rule / 「Cache Everything」类规则。
- 源站为 FastAPI/Starlette 风格后端：未匹配路由统一回 `404 application/json`（如 `{"detail":"..."}`），且 404 响应带可缓存指令（本例 `Cache-Control: max-age=14400`）。
- 执行机可直连目标 443；**必须 `--noproxy '*'`**（走平台 mitm/本机代理常被 CF 在 TLS 层 RST：`TLS connect error:0x0A000126 unexpected eof`，6/6 复现）。
- 请求头带 `Accept: text/css,*/*;q=0.1`（与缓存规则的资源类型判定对齐）。
- 同一条带唯一随机 query 的 URL 需间隔约 60s 重复请求至少 3 次；缓存写入受 colo/时机影响，换 cb 的新 URL 可能连续 MISS 属正常。

## 复现步骤（照抄改域名即可）

```bash
T=https://<TARGET_HOST>
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36'
CB=$(date +%s%N | cut -c1-8)          # 本次唯一缓存键，四条请求必须完全相同

# ── 0) 阳性对照：证明该 zone 的静态缓存通道正常（否则后面的 MISS 无意义）
curl -sS --noproxy '*' --http1.1 -A "$UA" -D - -o /dev/null \
  "$T/favicon.svg?v=20261014" | grep -iE '^(HTTP/|cache-control|cf-cache-status|age)'
#   期望：HTTP 200 + image/svg+xml + Cache-Control: max-age=... + cf-cache-status: HIT + Age: <非0>

# ── 1) 第一发（MISS）：API 路径 + 静态后缀
curl -sS --noproxy '*' --http1.1 -A "$UA" -D s1.hdr -o s1.body \
  -H 'Accept: text/css,*/*;q=0.1' "$T/api/products/x.css?cb=$CB"
#   判定：HTTP 404 + Content-Type: application/json
#         + Cache-Control: max-age=14400
#         + cf-cache-status: MISS（无 Age 头）
#   源站 404 却自带 4 小时可缓存指令 ⇒ 误配置的必要条件成立

# ── 2) 间隔约 60s 后原样重放三次（HIT，Age 递增）
for i in 1 2 3; do
  sleep 60
  curl -sS --noproxy '*' --http1.1 -A "$UA" -D rep$i.hdr -o rep$i.body \
    -H 'Accept: text/css,*/*;q=0.1' "$T/api/products/x.css?cb=$CB"
  grep -iE '^(HTTP/|content-type|cache-control|cf-cache-status|age)' rep$i.hdr
  sha256sum rep$i.body
done
```

期望结果（实测时序）：第 1 发 `404 / 28B / application/json / max-age=14400 / MISS`；第 2~4 发 `HIT`、`Age: 60 / 64 / 69`，四次 body 逐字节一致（本例为 `{"detail":"商品不存在"}`）。

## 判据（缺一不可）
1. 缓存型 URL 返回的是**源站动态错误体**（`application/json` 的 FastAPI 404），不是静态文件。
2. 同 URL 首次 `MISS`（无 Age）→ 后续 `HIT` 且 `Age` 单调递增，body 逐字节相同 ⇒ 确为边缘缓存回放。
3. 有静态资源阳性对照（`/favicon.svg` 或任一 `*.js` → `HIT` + Age 递增），排除「该 zone 整体不缓存」造成的假阴性。
4. 同一 `cb` 随机 query 进缓存键：换一个 cb 就是新对象，所以判定必须锁死同一条 URL。

## 必做的阴性对照（决定定级，不能省）

| 对照 | 请求 | 预期 | 说明 |
|---|---|---|---|
| 会话语义接口 | `GET /api/member/me.css?cb=<rand>`、`GET /api/orders.css?cb=<rand>` | `404 / no-store / cf-cache-status: validate control` | 含会话/订单语义的路径显式 no-store ⇒ **cache deception 不成立**，不可升级为鉴权绕过 |
| 动态 API 基线 | `GET /api/settings/public`、`/api/products`、`/api/posts` | `200 JSON + cf-cache-status: DYNAMIC`，无 Age | 证明正常 API 不进缓存 |
| HTML 基线 | `GET /zh-cn/` | `200 text/html + DYNAMIC`，无 Age | 证明页面不进缓存 |
| unkeyed header | `GET /zh-cn/?cb=<rand>` 带 `X-Forwarded-Host` / `X-Host` / `X-Original-URL` 注入 marker，再不带头发同 URL | 两次 body sha256 一致、marker 命中 0、`DYNAMIC` | 无未键控头反射 sink ⇒ **缓存投毒不成立** |
| 可缓存 URL 上的注入 | 在 `.css` 可缓存 URL 上带 `X-Forwarded-Host` 等 marker 复取 | body 与无头版 sha256 相同、marker 零反射 | 即使 URL 可缓存，内容也不受未键控头影响 |
| 真实商品可达性 | `GET /api/products/<真实 sku>`（如 go_month / plus_month / pro100_upgrade） | 正常 200 商品 JSON | 后端把 `x.css` 整体当 sku 查询，真实 sku 无以 `.css` 结尾者 ⇒ 命中不了真实商品数据 |

## 常见失败原因 / 假阴性排查
- **走代理**：平台 mitm 或本机 HTTP 代理会在 TLS 握手阶段被 CF RST（`unexpected eof`），必须 `--noproxy '*'`；必要时 `--http1.1`。
- **缓存未写入**：新 cb 的 URL 可能连续 MISS（colo/时机相关）。判据必须建立在**已观察到 MISS→HIT(Age 递增) 的同一条 URL**上，不能凭单发 MISS 或单发 HIT 下结论。
- **把 `Age` 当源站头**：`Age` 只由缓存层加；无 `cf-cache-status` 时不要臆断。
- **误升级**：只看「404 被缓存」不够。必须逐条做会话语义接口的 `no-store` 对照与 unkeyed header 差分；两者任一成立才谈得上 cache deception / 缓存投毒。
- **Accept 头缺失**：不带 `Accept: text/css,*/*;q=0.1` 时部分规则不命中，得到 404 但不进缓存。

## 影响判定与定级（low）
- 被缓存内容为常量错误串（`{"detail":"商品不存在"}`），不含用户 / 订单 / 会话数据。
- 缓存键含验证者独占的随机 query，不落真实用户流量，无法影响正常用户。
- 后端把 `x.css` 整体作为 sku 值查询，真实 sku 集合中无以 `.css` 结尾者，取不到真实商品数据。
- 结论：仅记录 Cloudflare 缓存规则误配置（`max-age=14400` × 静态后缀判定 × 未排除 `/api/*`），实际影响是边缘缓存槽位被常量 404 占用。

## 修复建议
- Cache Rule 增加 `URI Path not starts with /api/`（或 `not matches "/api/*"`）排除条件。
- 源站对 404/4xx 响应不要输出 `Cache-Control: max-age=*`；统一 `no-store` 或短 TTL。
- 确认 `Vary`/缓存键包含会话语义所需的维度，避免任何按身份渲染的响应进入共享缓存。