# Route Admin API：零凭据读构建版本/副本拓扑 + 写端点缺鉴权 + referer 归属判定

## 0. 一句话
运营后台的 NestJS API 有三个「前缀级」缺口：① `/api/system/version` 匿名回吐构建版本与后端副本标签；② `/api/eco-proxy/v1/version/set` 等写端点未挂令牌守卫（DTO 校验先于鉴权，201 空体）；③ `/api/eco-proxy/v1/auth/resolve-domain` 把 `referer` 的 host 精确映射成 eco `clientId`，零凭据即可判定某后台主机归属哪个租户，并暴露内部 Keycloak 网关地址。

## 1. 前置
- 零账号 / 零 Cookie / 零 Authorization，只要能解析目标主机并出网（可经 CDN）。
- **必须 `curl -sk --noproxy '*'` 直连**：走本机或平台 mitm 代理会被改写、TLS EOF → 一整轮假阴性。
- 桌面浏览器 UA；串行 ≤1 发/秒。

## 2. 三条主判据

### ① 匿名读构建版本与后端副本标签
```bash
H='https://<HOST>'
for i in 1 2 3 4; do
  curl -sk --noproxy '*' -D - "$H/api/system/version" | tail -1
done
```
命中：
```json
HTTP/2 200  content-type: application/json; charset=utf-8
{"version":"v0.0.113-01cloud-prod","instance":"admin-growth.growth.prod1","envBar":false}
```
连续采样 `instance` 在 `...prod1 / prod2 / prod3` 之间轮转 ⇒ 至少 3 个后端副本，同时泄露构建号、部署代号（`01cloud`）、k8s 命名空间语义（`admin-growth` / `growth` / `prod`）。
该路径在匿名可取的 `/api/docs-json` 里自述为「public method：用于验证 prod/preprod 路由，包括无授权时」。

### ② 写端点零凭据可调用（201）
```bash
curl -sk --noproxy '*' -X POST -H 'content-type: application/json' \
  -d '{"clientVersion":"probe-149073"}' "$H/api/eco-proxy/v1/version/set" -D -
```
- `{}`（缺字段）→ **400** `{"message":["clientVersion must be a string"],...}` ⇒ **DTO 校验先于鉴权**；
- 字段齐全 → **201**、content-length: 0、无 Set-Cookie；
- 同批 33 条其余写方法（upload / excel-import / configurations/save|delete|normalize / rules/{id}/status / backfill-*）空 body 一律 **401/43B** ⇒ 不是全站放行，是这一支漏挂守卫。
- 边界：本轮未观测到写入后的状态变更（`system/version` 不变、resolve-domain 的 `fingerprint` 仍为空），**只能定「缺鉴权的写入口」，不能宣称已造成下游影响**。
- 收尾请写回前端常量（本例 `clientVersion="4.0.0"`），避免残留探针值。

### ③ referer = 精确 host→clientId 归属判定器
```bash
curl -sk --noproxy '*' -H 'referer: https://<some-panel-host>/' \
  "$H/api/eco-proxy/v1/auth/resolve-domain"
```
命中：`200 {"realm":"multitenant","clientId":"route-admin","url":"https://gate.<internal-eco-domain>","fingerprint":""}`
换 referer host 可得到不同 clientId（实测同服务对 promo-content 回 `route-admin`，对 adminauth / admin-t2-services 回 `global-admin`）。
宽松度：`http/https`、大小写、带路径与 query 都可（只取 Origin host）。
**阴性**：`panel.bet.evil.example`、`x.<host>`、裸 host 无 scheme → `500 {"message":"Failed to resolve realm","statusCode":500}` ⇒ 精确 host 映射，非后缀/通配，不能拿任意域批量枚举租户。

## 3. 阴性面（先做，避免把「被墙」写成「不通」）
30 条业务 GET × 双档（裸 / 带 referer）= 60 发，**两档完全同形 401/43B** `{"message":"Unauthorized","statusCode":401}`。
- 401 与 404 可二分（`/api/tenant-features`=401 vs `/api/tenant-featurez`=404 `Cannot GET ...`）⇒ 是应用层租户级 Bearer 守卫，不是边缘/WAF 统一拦截；
- `OPTIONS /api/rules` → 204 + `access-control-allow-origin:*` + `allow-methods GET,HEAD,PUT,PATCH,POST,DELETE` ⇒ 请求确已进入 NestJS。
鉴权真实契约（从匿名可读的 1.62MB bundle 逆出）：`Authorization: Bearer <keycloak.token>` + `x-eco-access-filter: JSON.stringify([{projectCode,tenantCode}])`，Keycloak adapter `onLoad:"login-required"`。
故该面唯一入口是内部 Keycloak 合法令牌；**referer 门只存在于 resolve-domain 一支，对业务面无门**（别把 referer 当万能钥匙）。

## 4. 常见失败原因
| 现象 | 原因 |
|---|---|
| 000 / TLS EOF / 空体 | 走了代理，必须 `--noproxy '*'` |
| 200/538B HTML | Vite SPA 兜底：路径没带 `/api` 前缀，或用了大写 `/API/` |
| 404 | 尾斜杠、双斜杠、`%2f`、`.json` 后缀；路由未注册 |
| 400 而不是 401 | 你打到了「校验先于鉴权」的写端点，这是命中信号，不是失败 |
| resolve-domain 恒 500 | referer 不是已登记 host（精确匹配），或只发了 Host 没发 referer |

## 5. 影响与定级
成立：构建版本 + 后端副本数/命名空间 + 内部认证网关地址泄露；写入口缺鉴权；主机→租户归属可零凭据判定。
未成立：未取得任何令牌、未进入业务面、未证实 version/set 能驱动下游行为。故 low。