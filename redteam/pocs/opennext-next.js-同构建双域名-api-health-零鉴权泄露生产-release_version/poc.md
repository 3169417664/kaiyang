# /api/health 零鉴权泄露生产发布串与上游探测明细（同构建两域运行时分叉）

## 一句话
同一 OpenNext 活构建部署在两个域名上（同一 `dpl_id`、同一 `version`），`GET /api/health` 在**零凭据**下返回 `environment` / `release_version` / `diagnostic_proxy{outcome,upstreamStatus,elapsedMs}`。两域对同一探测路径给出稳定相反的取值（一侧 `healthy`/200/225ms，另一侧 `timeout`/null/8487ms），可作为「同构建、不同运行时/上游」的判定锚点，并顺带拿到「该实例渠道适配器不可用」的运行态证据。

## 前置条件
1. 两域均可直连；Cloudflare 前置。
2. **必须带浏览器类 UA**：curl 默认 UA 会命中前置按 UA 分流的桩，任意路径统一 200/16B `{"success":true}` —— 这是本类目标最常见的假阳性来源。
3. `curl 8.x`，全程 `-k --noproxy '*'` 直连（记录代理会改写响应/TLS EOF = 假阴性）。
4. 零账号、零 Cookie、零 Authorization。
5. 串行，间隔 ≥3s（边缘与企业侧均有速率限制）。

## 复现步骤

### 0) 同构建证明（必做，否则后面的分叉只是「两个不同站」）
```bash
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'
for H in https://<hostA> https://<hostB>; do
  echo "== $H"
  curl -sS -k --noproxy '*' -A "$UA" -D - -o /dev/null "$H/" | grep -iE 'x-opennext|x-powered-by|^server'
  curl -sS -k --noproxy '*' -A "$UA" "$H/api/version" -w '\n[http=%{http_code} %{size_download}B]\n'
  curl -sS -k --noproxy '*' -A "$UA" "$H/" | grep -oE 'dpl_[A-Za-z0-9]+' | head -1
done
```
判据：两域 `x-opennext: 1` 一致；`/api/version` 同一 version 串（本例 `9f8b487`）；首页 `data-dpl-id` 同一 `dpl_...`（本例 `dpl_HGZNUaxj4Y3DDhf8c6VZGbqLyKjh`）⇒ 同一构建。任一不一致，则不能按本条外推，改按「两个独立部署」处理。

### 1) 主判据：/api/health 零凭据读运行态
```bash
curl -sS -k --noproxy '*' -A "$UA" "$H/api/health" -w '\n[http=%{http_code} %{size_download}B]\n'
```
期望结构（字段名逐字）：
```json
{"environment":"prod","release_version":"prod-<yyyymmdd>-<hhmmss>","status":"ok",
 "diagnostic_proxy":{"outcome":"healthy","upstreamStatus":200,"elapsedMs":225}}
```
两域实测分叉：
- 正常侧：`200 / 186B`，`diagnostic_proxy.outcome=healthy`、`upstreamStatus=200`、`elapsedMs=225`
- 异常侧：`504 / 81B`，`diagnostic_proxy.outcome=timeout`、`upstreamStatus=null`、`elapsedMs=8487`

判据三件套：① `release_version` 是**生产**发布串（带日期-时刻，非 testing/dev）；② `diagnostic_proxy` 给出上游 HTTP 状态码与毫秒耗时（不是笼统 ok/bad）；③ 同构建两域取值不同，且间隔 ≥3s 复测稳定复现同一分叉（排除缓存/CDN 抖动）。

### 2) 运行时分叉的业务侧旁证（可选，但能把「健康检查差异」落到「渠道不可用」）
```bash
curl -sS -k --noproxy '*' -A "$UA" -m 30 -X POST "$H/api/channel/vcard/verify" \
  -H 'Content-Type: application/json' -d '{"cardInfos":["!!!!!!!!!!!!"]}' \
  -w '\n[http=%{http_code} %{size_download}B time=%{time_total}s]\n'
```
- 正常侧：`200 / 155B` `{"code":7004,...,"msg":"请求过于频繁..."}` ⇒ 渠道可用、有业务级限流。
- 异常侧：`-m 30` 下 exit 28、`http_code=000`、`size_download=0`、`time_total≈25s`，三次均同 ⇒ 请求挂死在上游调用，**无任何响应体**。

### 3) 主机存活对照（排除「整站挂了」）
```bash
curl -sS -k --noproxy '*' -A "$UA" -X POST "$H/api/order/check-coupon" \
  -H 'Content-Type: application/json' -d '{}' -w '\n[http=%{http_code} %{size_download}B]\n'
```
期望 `400 / 30B` `{"error":"券码不能为空"}` ⇒ 同一主机其它路由毫秒级正常返回，故步骤 2 的 25s 挂死是**该渠道适配器/其上游**的问题，不是主机或网络。

## 影响与边界（如实）
- 可直接利用的只有信息面：零凭据暴露 `environment`、生产 `release_version`（可精确对到发布批次）、上游探测 `outcome` + HTTP 状态 + 耗时。定 **low / info-leak**。
- **不能**由此断言「兑换凭证校验被绕过」：异常侧在 vcard/verify 上**从未取到任何响应体**（三次全是 curl 28 / 000 / 0B）。「任意字符串判为可用」在该侧既未证实也未证伪。只能断言：同构建、不同运行时/上游，行为可观测地分叉。
- 不要把客户端超时（000）当作 HTTP 状态，更不要当作「鉴权拦截」或「端点存在」的证据。
- 不要用 curl 默认 UA 的 200/16B `{"success":true}` 作任何结论。

## 失败时常见原因
1. **curl 默认 UA** → 前置 UA 分流层统一 200/16B `{"success":true}`，看着「通」但全是假的（最常见）。
2. **走记录代理 / mitm** → 响应被改写、000、TLS EOF。
3. **打错域**：同构建常有多个别名域，配置各不相同；不先做步骤 0 就把一侧结论套到另一侧。
4. **把 /api/health 的 504 当站点故障** → body 仍是完整 JSON，说明应用层正常，只是上游探测超时。
5. **诊断类端点参数契约**：同族 `/api/diagnostics/route-probe` 需 `request_id=route-<32hex>-<suffix>` 形式，格式不对回 404 而非诊断结果。

## 证伪条件
- `/api/health` 需要 401/403 或会话校验；
- 或响应体不含 `environment|release_version|diagnostic_proxy` 任一字段；
- 或两域 `/api/version` / `data-dpl-id` 不一致（则不是「同构建分叉」，本条不成立）。