# 管理端 SPA 构建产物匿名可读 + 硬编码 Azure OpenAI api-key

## 结论

管理端前端产物 `/assets/<name>-<hash>.js` 无任何鉴权即可下载，文件内把品牌 Azure OpenAI 部署的 api-key 明文写死，并由浏览器侧直连 `https://<resource>.openai.azure.com/openai/deployments/<deployment>/chat/completions?api-version=<ver>` 调用。

- **泄露本身成立**：托管桶/CDN 上的构建产物匿名可读，任何能访问该管理端静态资源的人都能读到该 key。
- **可利用性要单独判**：Azure OpenAI 的 api-key 只在对应资源端点 `https://<resource>.openai.azure.com` 上鉴权。本次实测该资源名权威 DNS 明确 NXDOMAIN、CT 日志零证书，说明资源已被删除/改名 → key 格式合法但无处调用，无法盗用配额。

## 前置条件

- 能访问管理端 SPA 的域名（静态资源匿名为常态，不需要 Cookie/token）。
- 本机直连：`curl --noproxy '*'`（平台/SYSTEM 代理常把 200 变 403/502/超时，是最常见的假阴性）。
- 不要向第三方云（Azure/OpenAI）发起真实推理请求来"验活"。

## 复现步骤

### 0) 定位构建产物

```bash
H='https://<admin-host>'
curl -sk --noproxy '*' "$H/" -o index.html
# 从首页/入口 JS 里收集 chunk
grep -oE '/assets/[A-Za-z0-9._/-]+\.js' index.html | sort -u
# 若入口 JS 是动态 import，再从入口 chunk 里继续 grep 文件名
```

Vite 产物形如 `/assets/data.form-ff5dd398.js`，hash 随每次构建变化，必须从线上首页取，不能沿用旧文件名。

### 1) 零凭据拉 chunk（取证）

```bash
curl -sk --noproxy '*' -D data.form.hdr \
  "$H/assets/<name>-<hash>.js" -o data.form.live.js
sha256sum data.form.live.js
```

**判据（全部满足才算匿名可读）**

| 项 | 期望 |
|---|---|
| 状态行 | `HTTP/1.1 200 OK` |
| Content-Type | `application/javascript` |
| Content-Length | 非 0（本次实例 11023 B） |
| Last-Modified | 与当前线上构建时间一致（本次 2026-11-03） |
| 请求头 | 不带 Cookie / Authorization / token |

若返回 403/HTML 登录页 → 资源目录确有访问控制，停止该面。

### 2) 扫凭据

```bash
grep -oE '(api[-_]?key|apikey|secret|access[-_]?token)"?\s*[:=]\s*"[A-Za-z0-9_.-]{16,}"' data.form.live.js
grep -oE 'https://[a-z0-9-]+\.openai\.azure\.com[^"'"'"']*' data.form.live.js
grep -oE 'https://[a-z0-9-]+\.(cognitiveservices|services\.ai)\.azure\.com[^"'"'"']*' data.form.live.js
```

命中形状（实际 key 已脱敏）：

```js
N.post("https://<resource>.openai.azure.com/openai/deployments/<deployment>/chat/completions?api-version=<ver>",
  a, {headers:{"Content-Type":"application/json","api-key":"<REDACTED>"}})
```

同时记录调用上下文（哪个业务功能：本次为管理端「AI 生成标签」，`max_tokens:4000, temperature:0.7`），用于说明影响面。

### 3) 判可利用性：资源端点是否存在（关键，替代真实调用）

```bash
# 两个独立 DoH，交叉验证
curl -s "https://dns.google/resolve?name=<resource>.openai.azure.com&type=A"
curl -s -H 'accept: application/dns-json' \
  "https://cloudflare-dns.com/dns-query?name=<resource>.openai.azure.com&type=A"

# 证书透明度：该资源名是否曾存在/是否仍有证书
curl -s "https://crt.sh/?q=<resource>&output=json"
```

**判据**

- `Status:3`（NXDOMAIN）+ Authority 为 `openai.azure.com SOA`（如 `ns1-07.azure-dns.com`）→ 资源名不存在，key 无对应服务端，**不可利用**。
- `Status:0` 且有 A/CNAME → 资源存在，继续按"未授权使用云配额"评估（此时也不要直接打推理接口，先看是否有更轻量的鉴权探测端点）。
- **必须做阳性对照**：`api.openai.com` 应有 A 记录，排除解析器故障导致的假 NXDOMAIN。
- 变体后缀一并确认：`*.cognitiveservices.azure.com`、`*.services.ai.azure.com`、`*.openai.azure.cn`、`*.azurewebsites.net` 同为 NXDOMAIN 才能下"资源不存在"的结论；`crt.sh?q=<resource>` 返回空数组是强佐证。

### 4) 边界

- key 格式合法（32 位十六进制）≠ key 可用。
- 前端下发 key 意味着：**一旦资源存在，任何匿名访客都能消耗其配额**。这是潜在风险，不是当前现实风险，报告中必须区分。
- 若线上主机已不可达（EdgeOne/防火墙对出口 IP 封禁：80 返回 `msg: <host>:80 is ban`），沿用当日已固定的 sha256 存档，不要凭空重造。

## 失败时的常见原因

| 现象 | 原因 |
|---|---|
| 403 / 502 / connect timeout | 走了本机代理；加 `--noproxy '*'` 或 `Session.trust_env=False` |
| chunk 404 | hash 随构建变化，必须从线上 index.html / 入口 chunk 重新取文件名 |
| grep 不到 key | 只扫了主 bundle；懒加载 chunk（如 `data.form-*.js`）才含业务配置 |
| 误判"可利用" | 只看了 key 格式没验资源端点；必须跑 DoH + crt.sh |
| 误判"不可利用" | 没做阳性对照（api.openai.com），把解析器故障当成 NXDOMAIN |

## 修复建议

1. 从前端产物移除云凭据，改为服务端代理调用（浏览器只与自有后端交互）；对托管桶/CDN 做密钥扫描。
2. 即便资源端已删除，仍需排查该 key 公开期间（本例 Last-Modified 起 16 天以上）是否产生异常调用/费用；若资源被重建，必须换新 key 且禁止下发前端。
3. 管理端静态资源目录加访问控制（认证/来源限制），避免构建产物被匿名批量抓取。
4. CI 接入 secret 扫描（gitleaks / trufflehog）防止硬编码凭据再次进入前端构建。
