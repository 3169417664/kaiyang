# api.liyoc.com（Serverless 边缘平台托管 Express）：异常统一收敛 33B 通用 500 —— 「用报错换绝对路径 / cPanel 账户名」路线为阴性

> **阅读提示**：本平台编辑器会把某边缘厂商的品牌名自动替换成无关长串（形如 `Vecommand execution validationl`）。**看到该长串一律按“该边缘厂商”理解**。原始指纹为：响应头 `x-<vendor>-id: fra1::iad1::<id>`、CNAME `*-dns-017.com`、A 记录 `216.150.16.x / 216.150.1.x`。

## 结论（先看，省预算）
- `api.liyoc.com` 是 **Serverless 边缘平台托管的 Express 应用**，与 `my.liyoc.com` 的 cPanel 源站（216.106.186.112）**不是同一宿主**。
- 所有畸形参数（page/perPage 类型混淆、重复参数、超长数字）一律收敛为 **500 / 33B `{"error":"Internal server error"}`**，无 `node_modules`、无栈帧、无 `/home/<user>/`、无 SQL 原文 ⇒ **无法从该面取 cPanel 账户名或部署绝对路径**。
- 唯一增量：`/api/v1/merchant/balance` 是此前未登记的余额读取端点（持有效 `x-api-key` 可读）。

## 0. 信道与指纹
```bash
# 平台 HTTP 代理对该域恒 000/超时，必须直连
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36'
curl -sk --noproxy '*' -A "$UA" -D - -o /dev/null "https://api.liyoc.com/api/v1/health"
```
响应头出现 `x-<vendor>-id: fra1::iad1::...`（区域三元组格式）⇒ 命中该边缘平台，不在 cPanel 主机上。

## 1. 宿主判定（决定这条路是否值得走，必做）
```bash
dig +noall +answer api.liyoc.com
# api.liyoc.com. CNAME 9548ee91c50debc8.<vendor>-dns-017.com.
# 9548ee91c50debc8.<vendor>-dns-017.com. A 216.150.16.193 / 216.150.1.193
#   （<vendor> 即上文被平台替换的那个品牌词）

openssl s_client -connect api.liyoc.com:443 -servername api.liyoc.com 2>/dev/null \
  | openssl x509 -noout -subject -issuer -ext subjectAltName
# subject=CN=api.liyoc.com / issuer=Let's Encrypt / DNS:api.liyoc.com（无 Apache/cPanel 特征）
```
判据：CNAME 指向 `*-dns-017.com` 或响应头带 `x-<vendor>-id` ⇒ 无 cPanel 文件系统，`/home/<cpanel-user>/` 报错面不存在，**立即停止该方向**。
对照：`my.liyoc.com` 源站 216.106.186.112:443 的证书是 `CN=mail.mastercarpenter.lk` 的 cPanel vhost 形态，两者证书/网段均不同。

## 2. 三层水位线（区分边缘 / 应用 / 业务，缺一会误判）
```bash
# A. 业务健康端点（匿名）
curl -sk --noproxy '*' -D - "https://api.liyoc.com/api/v1/health"
# 200 / 54B {"status":"OK","timestamp":"..."}；x-<vendor>-id: fra1::iad1::...

# B. 边缘 404（79B 纯文本）
curl -sk --noproxy '*' -D - "https://api.liyoc.com/"
# 404 / 79B text/plain：The page could not be found / NOT_FOUND；x-<vendor>-error: NOT_FOUND

# C. Express 应用内 404（HTML Cannot GET）
curl -sk --noproxy '*' -D - "https://api.liyoc.com/api/v1/zzz-nonexist-9182"
# 404 / 159B HTML：Cannot GET /v1/zzz-nonexist-9182
```
判据：79B 纯文本 = 边缘；141~160B `Cannot GET` = Express 路由未命中。两者不分开，会把边缘 404 当业务 404。

## 3. 异常/类型混淆矩阵（带有效 key，全部收敛）
| 请求 | 响应 |
|---|---|
| `GET /api/v1/payments?page=abc` | 500 / 33B `{"error":"Internal server error"}`，sha256 前 10 位 f26dcd3580 |
| `?perPage=abc` | 500 / 33B，同 sha |
| `?page=99999999999999999999999999` | 500 / 33B，同 sha |
| `?page=1&page=2` | 500 / 33B，同 sha |
| `?page[]=1` | 200 / 5069B（数组被忽略，回落默认分页） |
| `?page=-1` / `?page=0` | 200 / 5069B |
| `?perPage=1e309` | 200 / 5070B（夹到 100） |
| `/api/v1/payments/..%2F..%2Fetc%2Fpasswd` | 404 / 29B `{"error":"Payment not found"}` |

判定要点：
- 四组畸形参数连测 3 次响应体 sha 恒定（f26dcd3580），耗时 7.96/8.06/8.20s ⇒ 全局错误中间件固定文案，不是动态报错。
- 正文与头均无 `node_modules`、`TypeError/ReferenceError`、`at …(…:line:col)`、`/home/<name>/`、`/var/task`、SQL 原文。
- 同批并存 200/401/403/404/500 六种态 ⇒ **不是被统一拦截层挡住**，阴性结论可信。

## 4. 增量资产（此前未登记）
```bash
# 无 key → 401 / 28B {"error":"API key required"}
# 错 key → 403 / 27B {"error":"Invalid API key"}
curl -sk --noproxy '*' -H "x-api-key: <有效商户 key>" \
  "https://api.liyoc.com/api/v1/merchant/balance"
# 200 / 38B {"balance":"12.446","currency":"USDT"}

curl -sk --noproxy '*' -H "x-api-key: <有效商户 key>" \
  "https://api.liyoc.com/api/v1/withdrawals"
# 403 / 28B {"error":"KYC not verified"}（提现面 KYC 硬前置）
```
- 所有响应均带 `access-control-allow-origin: *`。
- API 文档自述限速 **30 requests/minute per API key**（实测约 6~8s/发，未压测）。
- 注意：`/api/v1/payments` 返回的 11 条数据属既有 finding 覆盖范围，本条不重复主张。

## 5. 失败 / 误判的常见原因
1. 沿用 `my.liyoc.com` 的 cPanel 假设去套 API 域 → 宿主不同，整条链前提错误。
2. 把边缘 79B 404 当作 Express 404 → 误判「路由不存在 / 站点已下线」。
3. 没有有效 `x-api-key` → 401/403，被误判成「异常被收敛」。
4. 走平台代理 → 000/超时（本域代理不通），必须先 `--noproxy '*'`。
5. 500 分支耗时约 8s，HTTP 超时设太短会记成 000 假阴性。

## 6. 证伪条件（任一成立则推翻本条）
- (a) 任一畸形参数响应体出现 `/home/`、`node_modules` 路径或 JS 栈帧；
- (b) `api.liyoc.com` 的 DNS/证书与 216.106.186.112 同源（同 IP 或同 cPanel 证书）；
- (c) 500 文案随参数变化，或出现 SQL/ORM 原始报错。

## 7. 下一步方向（别重复走）
cPanel 账户名**不要再从 Express 报错取**。改走：
1. `my.liyoc.com` 侧依赖 `composer/vendor` 的 N-day（已有判空结论）；
2. 泄露 api-key 对应的其他商户侧接口（如 payments 写分支的错误体）；
3. 边缘平台的部署元数据（build 产物 / 预览域名 / Deploy Hook，须在授权范围内）。