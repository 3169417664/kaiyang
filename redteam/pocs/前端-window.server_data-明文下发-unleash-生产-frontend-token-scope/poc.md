# 前端 window.SERVER_DATA 明文下发 Unleash 生产 frontend token（历史存档回溯）

## 适用面
SPA/SSR 前台把构建期配置整块内联到 HTML：`window.SERVER_DATA`、`window.__ENV__`、`__NEXT_DATA__.runtimeConfig`、`assets/environment-specific-settings/settings.json` 等。
这类配置里常见真实生产密钥：分析埋点 write key、RUM key、功能开关（Unleash）frontend token、reCAPTCHA site key、GraphQL 基址。

核心认知：**当前页面被清理 ≠ 泄露消失**。只要历史快照进过 Wayback，密钥就能被反复取回、离线留档。清理只降低可见性，不构成修复——必须轮换。

> 同页 `SERVER_DATA` 里的 Amplitude write key / Grafana Faro key 另见 kb 1033、kb 1032；本条只讲 Unleash frontend token。

## 前置条件
- 公网可访问 `web.archive.org`，无需任何凭据、Cookie、账号。
- 目标前台曾把配置内联进 HTML（当前页面没有也可以直接查存档）。
- 若要把泄露的 key 真正「用起来」：需要能到达 `UNLEASH_URL`（通常内网/VPN，或目标侧 SSRF）。Unleash frontend token 只能访问 `/api/frontend`，是只读的，不能写 flag。

## 1) 当前页面 30 秒判定
```bash
curl -sS --noproxy '*' -A 'Mozilla/5.0' https://<TARGET_HOST>/ -o cur.html
grep -o 'SERVER_DATA[^<]\{0,800\}' cur.html
```
判据：出现 `window.SERVER_DATA='{ ... }'`，JSON 内含 `UNLEASH_API_KEY` / `UNLEASH_URL` / `UNLEASH_ENVIRONMENT`。
注意：内联串里的引号被转义成 `\"`，所以 grep 用 `UNLEASH` 关键字，别用 `"UNLEASH_API_KEY"`。

## 2) 当前已移除 → 枚举历史快照并复取原始 HTML
```bash
# 列出所有成功快照（跨年取几个 timestamp 即可）
curl -sS --noproxy '*' \
  'https://web.archive.org/cdx/search/cdx?url=<TARGET_HOST>/*&output=json&filter=statuscode:200&collapse=digest&fl=timestamp,original,statuscode,digest&limit=200'

# id_ 结尾 = 取原始 HTML，不走 Wayback 的页面改造/注入
for ts in <TS1> <TS2> <TS3>; do
  curl -sS --noproxy '*' -o "wb_$ts.html" \
    "https://web.archive.org/web/${ts}id_/https://<TARGET_HOST>/"
done

grep -oh 'UNLEASH_[A-Z_]*[^,}]\{0,120\}' wb_*.html | sort -u
```

判据（三件套，全部满足才算坐实）：
- `UNLEASH_API_KEY` 形如 `<scope>:<environment>.<64 hex>`；scope 为 `*` 表示**全部项目**，environment 为 `production` 表示生产 → 生产全项目只读 frontend token。
- `UNLEASH_URL` 指向内部开关服务域名（`unleash-*.<corp-internal-domain>`），本身就是内网资产拓扑泄露。
- 多个相隔数月/年的快照值逐字相同 → 长期暴露、非一次性误配。
- 当前页面已无该字段，只能说明「已清理」，不能说明 token 已吊销。

## 3) 尝试验证 token 是否仍有效（有回显才算）
Unleash frontend token 的正确利用点是 `GET /api/frontend`，成功响应形如 `{"toggles":[...]}`。
```bash
# a. 先解 DNS —— 内网域在公有权威上通常是 NXDOMAIN
dig +short <UNLEASH_HOST> A
curl -sS --noproxy '*' 'https://dns.google/resolve?name=<UNLEASH_HOST>&type=A' | head -c 400

# b. 若解析到 CDN / Front Door 前置 IP，用 --resolve 打一次
curl -sk --noproxy '*' --resolve <UNLEASH_HOST>:443:<IP> \
  "https://<UNLEASH_HOST>/api/frontend"

# c. 若有可疑前置网关（Front Door / AGW），伪造 Host 打一次
curl -sk --noproxy '*' -H 'Host: <UNLEASH_HOST>' \
  "https://<GATEWAY_HOST>/api/frontend"
```
判定：
- `HTTP 200` + 正文含 `toggles` → 泄露可直接转化为生产灰度开关/配置读取，严重度提为 high。
- 000 / 超时 / 无解析 → 只能证明「泄露」，不能证明「可用」；按 medium 如实记录，别把方向写成已打通。

失败常见原因：
- `<corp>.ad` 这类内网后缀没有公共委派 → 公有权威 NXDOMAIN（`Status=3`）。
- Front Door / 应用网关按 Host 路由，未登记的 host 一律 404，和 token 有效性无关。
- 出口不在目标内网/VPN；或目标已轮换 key（旧快照值自然失效，但泄露事实仍在）。
- 本机挂系统代理 / fake-ip 却没加 `--noproxy '*'` → 拿到代理页造成假 200 / 假 404，这是本类排查最常见的误判点。

## 4) 处置建议（给对方）
1. 立即在 Unleash 吊销/重建该 frontend token，并把 scope 从 `*` 收紧到单项目。
2. 从构建配置中移除 `UNLEASH_API_KEY` 内联，改由服务端按需下发。
3. 不要指望清理 Wayback 当修复——公开存档不可撤回，唯一有效动作是轮换密钥。

## 5) 记录模板
- 泄露位置：`window.SERVER_DATA`（URL / 快照 timestamp）
- 暴露窗口：最早快照 ~ 最后含该字段的快照（跨几个月即长期暴露）
- key 形态：`<scope>:<env>.<64hex>`（正文/工单中脱敏为 `<REDACTED>`）
- 可用性：有/无回显，附请求与状态码；无回显写明阻塞点（DNS / 网关 / 出口）
- 结论级别：仅泄露 = medium；/api/frontend 有 toggles 回显 = high