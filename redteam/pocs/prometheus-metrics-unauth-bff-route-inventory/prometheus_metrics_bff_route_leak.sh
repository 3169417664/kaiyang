# 公网 BFF `/metrics` 未鉴权 → 内部路由清单泄露（复现手册）

## 0. 适用场景 / 前提

- 目标是自研 BFF / 微服务（常见 Go，JSON 信封 `{"code":...,"msg":...,"data":...}`），
  进程内集成了 Prometheus client，默认在 `/metrics` 暴露文本指标。
- 该主机**没有**被边缘鉴权（Cloudflare Access / API 网关 / mTLS）覆盖，DNS 公网可解析
  且直接回源到进程 —— 典型是 Zero Trust 按 hostname 挂策略时的**覆盖遗漏**。
- 前置：目标域名可解析；不需要任何 Cookie / Authorization / 签名头。
- 与 `/actuator/prometheus`（Spring Actuator）区分：本类端点常由业务自己注册 handler，
  路径就是 `/metrics`，即使 `/actuator/*` 被拦也仍然开着。

## 1. 最小复现

```bash
H='https://<host>'
curl -4 -sk --noproxy '*' -A 'Mozilla/5.0' -D metrics.hdr "$H/metrics" -o metrics.body
wc -c metrics.body
head -3 metrics.body
```

命中时典型回显：

```
HTTP/2 200
content-type: text/plain
content-length: 577880
server: cloudflare
cf-cache-status: DYNAMIC

# HELP bff_api_code The code of api
# TYPE bff_api_code counter
bff_api_code{code="401",uri="GET/v3/greeter/hello"} 7
bff_api_code{code="403",uri="GET/v3/order/create"} 2
# TYPE bff_api_latency histogram
process_start_time_seconds 1793355717
process_max_fds 65536
```

体积因抓取时刻而异（实测 577,880 B ~ 596,427 B / 约 9,800 行），判据不看体积看格式。

## 2. 判据

三条同时成立才算命中，且**必须做反向对照**：

| 检查 | 命中表现 |
|---|---|
| 状态与类型 | 200 + `text/plain`（可能带 charset），`cf-cache-status: DYNAMIC` |
| 文本格式 | 含 `# HELP` / `# TYPE`，且有 `bff_api_code` / `process_*` / `go_goroutines` 等 |
| 业务标签 | 存在 `uri=` / `path=` / `endpoint=` 标签，值为 `GET /v3/xxx` 形式真实路由 |
| 反向对照 | 同主机 `/`、`/health`、`/api.json`、`/docs` 返回应用 404 信封，而 `/metrics` 独 200 |
| 阴性对照 | 同域其它内部平台 302 到 `<team>.cloudflareaccess.com/...`（证明是覆盖遗漏而非有意公开） |

如果 `/` 也是 200 且返回 SPA 外壳或业务信封，说明进程整体直连公网，
`/metrics` 只是同一问题的显式子集；此时把两者合并定性为「边缘鉴权覆盖遗漏」。

## 3. 从指标里榨情报（只读）

### 3.1 路由清单 + 返回码分布

```python
import re, collections
txt = open('metrics.body', encoding='utf-8', errors='replace').read()
routes = collections.Counter()
codes  = collections.Counter()
for line in txt.splitlines():
    if line.startswith('#'):
        continue
    m = re.match(r'(\w+)\{(.*)\}\s+([\d.eE+-]+)', line)
    if not m:
        continue
    labels = m.group(2)
    u = re.search(r'(?:uri|path|endpoint|route|handler)="([^"]*)"', labels)
    c = re.search(r'(?:code|status|status_code)="([^"]*)"', labels)
    if u:
        routes[u.group(1)] += 1
        if c:
            codes[(u.group(1), c.group(1))] += 1

print('== distinct routes:', len(routes))
for r in sorted(routes):
    print(' ', r)
print('== route x code ==')
for (r, c), n in sorted(codes.items()):
    print(f'  {c:>3}  {r}')
```

产出怎么用：

- 只出现 401/403 的路由 = 有鉴权但**路由真实存在**，是后续定向测试的精确靶点；
- 出现 200 且带 `uri` 的路由 = 匿名可用的接口（先只读验证）；
- 出现大量外部扫描路径（`/.env`、`/wp-login.php`）说明该服务已被扫描器盯过，
  可据此判断暴露时长与威胁面；
- `process_start_time_seconds` → 上线时间；`process_max_fds` / `go_goroutines` /
  `process_resident_memory_bytes` → 容量与并发画像（可用于评估 DoS 门槛，但不要实施）。

### 3.2 其它值得 grep 的标签

```bash
grep -oE '(host|instance|pod|service|namespace|tenant|version|env|release|commit)="[^"]*"' metrics.body | sort -u
```

常能拿到 K8s pod 名、namespace、部署版本/commit、租户 ID —— 直接喂给后续的
版本差分与租户越权测试。

### 3.3 先做凭据阴性扫描（决定定级）

```bash
grep -Ei 'postgres|mysql|redis|mongodb|dsn|password|passwd|secret|token|api[_-]?key|AKIA|BEGIN (RSA|EC|OPENSSH)' metrics.body
```

有命中即按 high/critical 处理并脱敏留证；无命中则只是路由/运行态泄露，定 low。
**不要把 "有 /metrics" 直接等同于可打**：指标通常只含计数器，写接口仍需鉴权。

### 3.4 内部路由的优先级

- `/internal/<domain>/*`（card / earn / partner / permission / role / red-packet 等）
  往往是后台服务间调用面，命名本身就是接口字典；
- 先无凭证请求，401/403 只证明路由存在；再用低权账号观察是否跨租户/跨角色；
- 所有写操作（transfer/withdraw/settle）只做通道判定，不实际发起变更。

## 4. 判否 / 常见失败原因

- **403 / 1020 / Cloudflare 拦截页**：边缘规则已生效，或该 hostname 已在 Access 应用列表。
- **200 但是 HTML**：拿到的是前端 SPA 或 CF 错误页，不是指标；看 `content-type`。
- **404 但 body 是 `{"code":404,"msg":"Not found"}`**：进程在，只是没注册 `/metrics`；
  换 `/metrics/`、`/prometheus`、`/actuator/prometheus`、`/debug/metrics` 再试。
- **401/暂不可用**：部分实现要求内网来源或 Bearer；先试带 `X-Forwarded-For: 127.0.0.1`、
  `X-Real-IP: 127.0.0.1`（仅用于判定是否按来源鉴权，不做绕过承诺）。
- **DNS 灰云（DNS-only）**：整台机器不经过 CDN，Access 无从生效，属架构问题，另记。
- **只看到 200 + `# HELP go_*` 没有业务 uri 标签**：仅运行态泄露，severity 降为 low；
  价值取决于是否含路由标签。
- **别把 "有 /metrics" 直接等同于可打**：很多 BFF 只暴露计数器，写接口仍需鉴权；
  应结合路由清单逐条做 401/405 通道判定，再决定是否升级。

## 5. 实例与边界（已验证）

- 主机：`https://api.infini-labs.xyz/metrics`（2026-11-02 实测，finding #93 / task#2）。
- 无 Cookie / Authorization 直取 200，`text/plain`，约 577,880 B（复测 596,427 B）。
- 泄露规模：**857 个唯一 uri 标签**，其中 **137 个 `/internal/*`**：
  `/internal/card`、`/internal/earn`、`/internal/partner`、`/internal/permission`、
  `/internal/role`、`/internal/red-packet` 等内部后台接口命名；
  另有 `bff_api_code{code,uri}` 返回码统计、`bff_api_latency` 直方图、
  `process_cpu_seconds_total` / `process_resident_memory_bytes` / `process_start_time_seconds`。
- 反向对照：同主机 `/`、`/health`、`/api.json`、`/docs` → 404 业务信封；
  `/v3/greeter/hello` → 401；`/debug/pprof/` → 404 Route Not Found。
- 阴性对照：同域 `nacos*` / `grafana*` / `argo*` / `kube` / `bytebase` / `admin*` 等
  28 个内部平台同期均 302 → `https://infini-labs.cloudflareaccess.com/...`，
  坐实本主机属 Access 规则覆盖遗漏。
- 凭据阴性：grep `postgres|redis|dsn|password|secret|token|AKIA` 无命中；
  未取得任何凭据或业务数据。
- 定级：**low**（本实例）——只泄露内部 API 面与运行态；其直接价值是给后续
  打 `/internal` 面提供 137 条接口命名。若指标里出现明文 token/DSN/租户密钥，
  应升 high/critical 并立即脱敏留证。

## 6. 修复建议（给客户）

- `/metrics` 绑定内网监听或独立管理端口，公网侧 deny；
- 若必须公网暴露，加 Bearer/基本认证 + IP allowlist，并在 CF Access 中为该 hostname 建应用；
- 指标标签不要塞完整原始 URI（用 route template，如 `/v3/order/{id}`），避免高基数与路径泄露。
