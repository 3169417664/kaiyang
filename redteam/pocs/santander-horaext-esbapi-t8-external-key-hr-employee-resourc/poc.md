# horaext 生产 bundle 泄漏 esbapi T8 external 网关密钥 → HR 员工数据资源族 per-key ACL 放行

## 0. 来源与定性
- 2026-11-14 06:01 UTC 前后，task#32 / finding_id=1585，verdict=verified / status=confirmed，意图 #57415
- ARTEX 执行机 python3 requests 直连（--noproxy，UA = iPhone Safari 16，请求间隔 ≥4.2s）
- 零账号、零 Cookie、零 TLS 客户端证书
- 定级 medium：生产网关应用密钥泄漏 + 未授权业务面可达（HR 员工数据资源族）；
  但仅剩用户 JWT 一道门未破，未取得任何员工/客户 PII

## 1. 凭据来源：生产 Angular bundle（不是 config.json）
入口：`https://horaext.<BANK_DOMAIN>/main.<hash>.js`（本例 `main.e1840fb4e62177af.js`）

**边缘 UA 门（关键前置）**：Akamai 按 UA 判定，裸 curl UA 返回 Access Denied；换浏览器/iPhone Safari UA 即 200。

bundle 内模块 3996 常量结构（值入库脱敏，复现时现拉现用）：

```js
production: true,
systemCode: "T8",
APP_KEY_EXTERNAL: "0734bf90...a18e37",   // 32 位 hex，本条使用的网关应用密钥
APP_KEY_INTERNAL: "2e64ca30...a71c8",    // 另一把（legacy/内部系，ACL 与本条资源族不同）
HUB_URL: "https://esbapi.<INTERNAL_CORP>",        // 内部 corp hub，仅作拓扑情报
URL_PROVISIONAL: "https://cross.api.<BANK_DOMAIN>"
```

要点：
- 该 key 与已知 cross.api 的 key（208c8cb4… / b85c29d3… / legacy 2e64ca30…）**均不同**，
  是仅用于 esbapi 侧的独立应用密钥；
- 同一 SPA 的 `/assets/config.json` 给字段语义与 RHSSO OAuth client
  （见 KB `spa-assets-config-json-rhsso-oauth-client-secret-unauth-leak`），
  bundle 给 esbapi / cross.api 两套 app key，两处互补；
- key 值随构建轮换，复现必须从当前 bundle 重新提取，不要照抄本文。

## 2. 三态定标（必须带阴性对照）

### (a) 基线：不带 key → 网关强制要求 gw-app-key
```http
GET /employee-data-management/v1/employee-detail HTTP/2
Host: esbapi.<BANK_DOMAIN>
User-Agent: <iPhone Safari UA>
x-santander-client-id: 1
```
```
HTTP 400  (86 B)
{"statusCode":400,"error":"Bad Request","message":"GW Api key not sent in request"}
```
→ 资源存在且被网关挡在 key 校验层（排除 404「资源不存在」）。

### (b) 带 bundle 泄漏的 key、同路径 → 越过网关，只剩用户 JWT
```http
GET /employee-data-management/v1/employee-detail?gw-app-key=<APP_KEY_EXTERNAL> HTTP/2
Host: esbapi.<BANK_DOMAIN>
User-Agent: <iPhone Safari UA>
x-santander-client-id: 1
```
```
HTTP 401  (120 B)
{"statusCode":401,"error":"Unauthorized","message":"Bad Credentials",
 "attributes":{"error":"JWT Sequence Invalid"}}
```
→ 网关 ACL 已放行，请求进了 HR 业务层，唯一未满足的是用户级 JWT。

同 key 复打同族资源，回显同形（证明是**整个资源族**被授权，不是单路径巧合）：

| 请求 | 结果 |
|---|---|
| `GET /employee-overtime-administration/v1/time-limits?gw-app-key=<KEY>` | 401 `JWT Sequence Invalid` |
| `GET /employee-assignment-allocation/v1/departments?gw-app-key=<KEY>` | 401 `JWT Sequence Invalid` |
| `POST /auth_convivencia/v2/token?gw-app-key=<KEY>` body `{}` | 401 `JWT Sequence Invalid` |

### (c) 阴性对照：同 key 打未授权资源 / 随机路径 → 403
```http
GET /humanresources/v2/workinghoursextension/?gw-app-key=<KEY>
GET /overtime/v1/overtime_requests?gw-app-key=<KEY>
GET /consult_data_collaborator/v1/collaborators?gw-app-key=<KEY>
GET /zzz_probe/v1/notexist?gw-app-key=<KEY>
```
```
HTTP 403  (115 B)
{"statusCode":403,"error":"Forbidden",
 "message":"Application key is not allowed to call this resource method"}
```
→ per-key ACL 是精确的 **method + resource** 级：同一把 key 只对 HR 员工数据族放行，
排除了「网关整体失守 / 统一兜底回显」的误判。

### (d) 跨网关对照：证明这把 key 属 esbapi，不是无效
```http
GET https://cross.api.<BANK_DOMAIN>/cryptographic_security/v1/keys
X-Application-Key: <APP_KEY_EXTERNAL>
```
```
HTTP 401   ← 不被 cross.api 接受
```
而 cross.api 自己的 key 同路径 → 405 `Supported methods: POST`（KB 1679）。
→ 401 的原因是「网关不对」，不是「key 假」。

## 3. 判据速查
| 现象 | 含义 |
|---|---|
| 无 key 400 `GW Api key not sent in request` | 资源存在，网关强制 key（阴性基线） |
| 有 key 401 `Bad Credentials / JWT Sequence Invalid` | **命中**：已越过 per-key ACL，到达业务层，只剩用户 JWT |
| 有 key 403 `Application key is not allowed to call this resource method` | key 对该 resource 无授权（ACL 精确，或换错 key） |
| 全程 404（含随机路径） | 路径前缀错，从 bundle grep 真实 basePath |
| Access Denied HTML | Akamai 按 UA 拦，换浏览器 UA |
| 假 200 / 代理页 | 没加 `--noproxy '*'` / `trust_env=False` |

## 4. 影响与边界
- 已证：esbapi 生产网关应用密钥随公网 bundle 泄漏，且 per-key ACL 放行
  `employee-data-management` / `employee-overtime-administration` /
  `employee-assignment-allocation` / `auth_convivencia` 这一族 HR 员工数据资源，
  匿名调用方可达业务层。
- 未证 / 未取：任何员工或客户数据（JWT 门未破）；`/humanresources/*`、`/overtime/*`、
  `/consult_data_collaborator/*` 对这把 key 明确 403。
- 故定 medium：凭据真实有效且 ACL 映射清晰，但尚未转化成数据面访问。
- 红线：不要批量枚举员工/客户 ID；不要对 HR 资源做写操作；同一会话内保持 ≥4s 间隔。

## 5. 修复建议
- 网关 app key 不得打包进公网静态资源；改用短生命周期、绑定来源（mTLS / IP 白名单 / DPoP）的凭证；
- per-key ACL 之外必须有用户级会话校验，不能「key 持有即可进业务层」；
- 泄漏的 T8 external / internal key 应立即轮换；
- 网关对 400/401/403 的差异过于清晰，等于免费公开授权矩阵，应做统一化处理。

## 6. 交叉引用
- 同网关、另一批 key、另一资源族（客户认证 / captcha / 短信 OTP / 凭证管理）：
  KB `santander-esbapi-gw-app-key-frontend-leak-unauth-backend-api`（id 1421）
- 同 SPA 同 bundle、cross.api Apigee 那套 key（DLECC 密钥交换）：
  KB `santander-crossapi-apigee-appkey-bundle-leak-acl-penetration`（id 1679）
- 同 SPA 运行时配置版凭据：KB `spa-assets-config-json-rhsso-oauth-client-secret-unauth-leak`（id 1677）