# Open Finance Brasil：mTLS 未在 TLS 层强制 → 敏感 family 只剩 Bearer 一道门

## 0. 结论与判据（先读这段，避免误报）

Open Finance Brasil（BCB 规范）的 FAPI 要求**受限 family**（accounts / customers / consents /
resources / loans / financings / payments 等）走 mTLS（BRCAC 客户端证书）+ Bearer 双门。
本次目标族在 TLS 层**从不发送 CertificateRequest**，应用层也不校验客户端证书：

- 不带客户端证书、不带 token → 受限 family 返回的是 **HTTP 401 `Invalid token provided`**（Bearer 层），
  而不是 `MTLS failure: client certificate not provided` / TLS 握手直接失败 → **mTLS 这一强制控制被完全跳过**，
  任何持有或窃得 access token 的人无需持证、可从任意地址调用受限数据 API。
- 公开 family（discovery / channels / admin metrics 等 BCB 规范里本就不要求 mTLS 的 API）无需凭据即可全量读取，
  用于证明「无证书也能到达这些路由」并做端点测绘，但**不能单独当作越权证据**。
- **最硬的判据是「同品牌主机对拍」**：同一受限路径在 `trust-<api>.api.<bank>` 回
  `400 invalid_client / mtls_status: missing`，在非 trust 的 `<api>.api.<bank>` 回 `401 Invalid token provided`。
  这直接说明 mTLS 只部署在 trust 那套 listener 上，非 trust 主机被降级为单 Bearer 门。
- 证书 SAN 顺带泄漏大量内部/外部主机名，是后续侦察的锚点。

已在两套不同栈上验证同一形态：

| 实例 | 栈 | 主机 | 来源 |
|---|---|---|---|
| A | Akamai edge | `openbanking.api` / `openbanking-h.api` / `open.api` | finding #1405 |
| B | Azure Apigee | `financiamentos.api` + `trust-financiamentos.api` | finding #1724 |

> 与本库 `openfinance-bcb-kong-admin-v2-metrics-unauth-endpoint-dump`（id=1420）的关系：
> 那条讲的是「admin/discovery 运维面漏配鉴权、业务面 mTLS 正常回 MTLS failure」；
> 本条讲的是**同一族网关的另一种部署形态：TLS 层没有 mTLS，业务面只回 Bearer 401**。
> 两者判据相反，必须先做 mTLS 探针再选条目，别把 kb 1420 的结论套过来。
> 反过来，若受限 family 回 `MTLS failure`，则本条不成立，走 kb 1420。

## 1. 前置条件

- 只需公网可达，**不需要任何凭据**：不提供客户端证书、不提供 Authorization token。
- 本机挂系统代理时必须 `curl --noproxy '*'`；否则会拿到代理页假 200。
- 请求间隔 ≥5s，UA 用移动端（iPhone Safari）或 okhttp，降低被边缘风控的概率。
- host 命名枚举：`<api>.api.<bank>`（生产）、`<api>-h.api.<bank>`（homologação，`-h` 后缀是常见预发命名）、
  `trust-<api>.api.<bank>`（要求 BRCAC 的那套 listener）、`open.api` / `open-h.api`（另一套 ALB+Spring 栈，路径分布不同）。
  品牌级子域常见形态：`openbanking` / `getnet` / `financiamentos` / `ccvm` / `consents` / `payments` 各自一套。

## 2. 步骤一：证明 TLS 层没有 mTLS（10 秒）

```bash
openssl s_client -connect <HOST>:443 -servername <HOST> -tls1_2 -msg < /dev/null
```

判据（任一命中即 TLS 层未强制 mTLS）：

```
No client certificate CA names sent
New, TLSv1.2, Cipher is ECDHE-ECDSA-AES256-GCM-SHA384
```

TLS1.3（去掉 `-tls1_2`，或 `-tls1_3`）同样无 CertificateRequest。已在两类栈的多台主机上逐一验证。
建议 `-msg` 再 `grep -i 'CertificateRequest'` 做机械判定，避免肉眼漏看。

## 3. 步骤二：公开 family 匿名可读（证明无证书可达应用层）

```bash
curl -sk --noproxy '*' -D - -A 'Mozilla/5.0' \
  'https://<HOST>/open-banking/discovery/v1/status' -o status.json
curl -sk --noproxy '*' -D - -A 'Mozilla/5.0' \
  'https://<HOST>/open-banking/channels/v2/branches' -o branches.json
curl -sk --noproxy '*' -D - -A 'iPhone; CPU iPhone OS 17_0 like Mac OS X' \
  'https://<HOST>/open-banking/admin/v2/metrics' -o metrics.json
```

实测回显（脱敏）：

```
HTTP/2 200
content-type: application/json
content-length: 3224          # discovery/v1/status，21 条 status，meta.totalRecords=21

HTTP/2 200
content-length: 66983         # channels/v2/branches
{"data":[{"participant":{"brand":"<BANK>","cnpjNumber":"<CNPJ>"},
          "identification":{"code":"0001","name":"CENTRAL"},
          "postalAddress":{...}}],
 "meta":{"totalRecords":3390,"totalPages":136},
 "links":{"last":"...page=136&page-size=25"}}

HTTP/2 200
content-length: 18343         # admin/v2/metrics（financiamentos 实例），26 条 endpoint 目录 + 调用统计
```

同族：`channels/v2/shared-automated-teller-machines` 42212B；homolog 的 branches 66720B / 3424 网点。
`admin/v2/metrics` 是品牌端点目录的免费地图（openbanking 族实测 112/17/26/23 条，合计 178 条），
拿它去枚举受限 family 的正确版本号与路径，比猜路径高效。

> 注意：channels/discovery/metrics 属于公开面，匿名 200 属预期行为，**不是漏洞本身**。
> 它的价值是：证明请求确实到达了应用层（而非被 TLS 层拒绝），并给出全量网点/ATM/端点测绘数据。

## 4. 步骤三：受限 family 只回 Bearer 401（核心判据）

```bash
curl -sk --noproxy '*' -D - -A 'Mozilla/5.0' \
  'https://<HOST>/open-banking/customers/v2/personal/identifications'
curl -sk --noproxy '*' -D - -A 'Mozilla/5.0' \
  'https://<HOST>/open-banking/financings/v2/contracts'
curl -sk --noproxy '*' -D - -A 'Mozilla/5.0' \
  'https://<HOST>-h/open-banking/accounts/v1/accounts'
```

```
HTTP/2 401
content-type: application/json
content-length: 94
{"errors":[{"code":"401","title":"Unauthorized","detail":"Invalid token provided"}]}
```

三者合起来才成立：

1. `openssl s_client` 无 `CertificateRequest`（无证书被要求）；
2. 受限 family 路径**存在且进入业务鉴权层**（不是 404、不是 TLS 拒绝）；
3. 返回的是 **`Invalid token provided`**（Bearer 层）而不是 `MTLS failure`。

即 BRCAC 客户端证书这一强制控制被跳过，攻击面从「必须有证书」降为「只需一个 access token」。
homolog 上 accounts / consents / resources / loans / financings 逐一复测，无一要求客户端证书。

financiamentos 实例上逐条命中同一 401（均为 94B 同形）：`/open-banking/financings/v2/contracts`、
`/open-banking/financings/v2/contracts/{contractId}/payments`、
`/open-banking/customers/v2/personal/identifications`、`.../qualifications`、`.../financial-relations`。
带 `Authorization: Bearer testtoken123` 仍回同形 401 —— 这是预期（假 token 被 Bearer 层拒），
不影响「mTLS 已被跳过」的结论。

## 4b. 步骤四：trust- / 非 trust 主机对拍（更硬的判据）

只看到一个 401 时，仍无法排除「边缘后面统一返回 401」的可能。用同一路径打同品牌的 trust 主机做对照：

```bash
curl -sk --noproxy '*' -D - -A 'Mozilla/5.0' \
  'https://trust-<API>.api.<bank>/open-banking/financings/v2/contracts'
```

```
HTTP/2 400
content-length: 101
{"error":"invalid_client","reference_id":"0.4bea1cb8.1794649387.12677920","mtls_status":"missing"}
```

对照结论：

| 主机 | 同一受限路径的响应 | 含义 |
|---|---|---|
| `<API>.api.<bank>`（非 trust） | `401 Invalid token provided` | mTLS 门不存在，只剩 Bearer |
| `trust-<API>.api.<bank>` | `400 invalid_client` + `mtls_status: missing` | mTLS 门正常，缺客户端证书被前置拦住 |

`mtls_status` 字段是服务端自报的 mTLS 判定结果，直接作为证据留存。两者响应体大小/结构不同
（401/94B 三字段 errors 数组 vs 400/101B error/reference_id/mtls_status），不是同一层生成的假回显。

## 4c. 步骤五：路由可信度分档（排除「统一拦截壳」）

```bash
curl -sk --noproxy '*' -o /dev/null -w '%{http_code} %{size_download}\n' \
  'https://<HOST>/open-banking/financings/v1/contracts'          # 不存在的版本
curl -sk --noproxy '*' -o /dev/null -w '%{http_code} %{size_download}\n' \
  'https://<HOST>/this-path-does-not-exist'
```

- 未实现的 BCB 路径 → 404 / 167B / 葡语 `O recurso solicitado não existe ou não foi implementado.`
- 完全未知路径 → 404 / 103B / 通用 JSON
- 真实受限 family → 401 / 94B / `Invalid token provided`

三种响应的大小与语义明确分档，说明 401 不是网关统一壳，而是业务鉴权层针对已注册路由给出的。

## 5. 步骤六：证书 SAN 泄漏内部主机名（侦察锚点）

```bash
openssl s_client -connect open.api.<bank>:443 -servername open.api.<bank> < /dev/null \
 | openssl x509 -noout -ext subjectAltName
```

回显约 100 条 DNS 名，含影像/ESB/登录等内部面（示例形态）：
`esbapi-imagem.api.<bank>`、`esbapi-cross.api.<bank>`、`cross.azure.api.<bank>`、
`gw-hi.<bank>`、`login-ext.<bank>` 等。价值：直接给出内部 API 命名，供后续针对性探测。

## 6. 判据汇总

| 现象 | 结论 |
|---|---|
| openssl 输出 `No client certificate CA names sent`，无 CertificateRequest | TLS 层未请求客户端证书 |
| 受限 family 回 401 `Invalid token provided` | 已越过 mTLS，只剩 Bearer（命中） |
| 同一路径真 trust 主机回 400 `invalid_client` / `mtls_status: missing` | mTLS 只覆盖 trust listener，非 trust 主机被降级（命中，最硬） |
| 受限 family 回 401 `MTLS failure: client certificate not provided` | mTLS 正常，本条不成立（走 kb 1420） |
| 公开 family / admin metrics 200 JSON | 预期行为，仅作「可达应用层」旁证与端点测绘 |
| 200 但 text/html | SPA 回落，非命中 |
| 404 葡语 `não foi implementado` | 路径/版本不存在，换 metrics 里的真实路径 |
| 403 / 挑战页 | 边缘 WAF/CDN 拦截：换移动端 UA、`--resolve` 钉源站、确认出口地域 |

## 7. 失败时的常见原因

- 走了系统代理/企业代理：假 200 或直接 403，必须 `--noproxy '*'`。
- 关掉了 SNI：Akamai/Apigee 前置按 SNI 选证书与路由，`-servername` 必带（HTTPS 请求同理）。
- 打错栈：`open.api` / `open-h.api` 是另一套栈，`/open-banking/*` 多为 404；先探 host 再探路径。
- 打错 listener：非 trust 与 `trust-` 是两套部署，结论不能互相套用；对拍时务必两边都打。
- 把公开 family 或 admin metrics 的 200 当成越权上报：会被打回，必须用受限 family 的 401 语义定级。
- `-h` 后缀环境可能只开放部分 family：逐个 family 试，不要用单个 404 下结论。
- 假 token 仍回 401：正常，别误判成「未命中」；本条的结论来自 mTLS 探针 + 主机对拍，不依赖有效 token。

## 8. 影响与后续路径

- 任何拿到（泄露/窃取/SSRF 中转得到的）Open Finance access token 的攻击者，不再需要 BRCAC 证书，
  即可从任意地址调用账户/客户/同意/贷款/融资等受限 API；证书这一「第二因子」失效，且不受源 IP 绑定约束。
- 公开面可被匿名全量抓取（网点、ATM、产品服务、端点目录与调用量），用于目标机构实体面测绘，
  `admin/v2/metrics` 还能暴露尚未在文档中出现的内部端点与版本。
- SAN 清单 → 对内部命名（影像、ESB、登录扩展）做定向探测与 vhost 枚举。
- 局限：本条只证明鉴权控制降级，**不产出客户数据**；要达成实际数据泄露仍需一个有效 access token
  （consent 授权链、客户端凭据泄露、SSRF 中转到 token 端点等），别把 401 直接写成「数据泄露」。

## 9. 修复建议

- 在边缘/网关层对受限 family 强制 `CertificateRequest` 并校验 BRCAC 链（含 holder/role），
  不要只在应用层查 `Authorization`；所有对外 listener（含非 trust 命名）都要挂同一套校验。
- 公开 family 与受限 family 分域/分 listener，公开面单独出口；非 trust 主机不该承载受限 family 路由。
- 收敛 `admin/v2/metrics` 等运维面，至少要求鉴权。
- 收敛证书 SAN，不要把内部主机名写进公网证书。