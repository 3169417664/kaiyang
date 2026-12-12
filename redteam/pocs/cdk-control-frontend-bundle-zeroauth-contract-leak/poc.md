# CDK Control 控制面前端 bundle 零鉴权可读：控制面全量契约测绘

## 一、结论与边界

自研卡源/兑换凭证运营后台「CDK Control」（Node，nginx 前置，`/login` + `/assets/app.js`）的会话中间件只覆盖业务路由；`/assets/` 下若干**显式文件名**未纳入鉴权，零 Cookie / 零 Authorization / 零 Token 即可完整下载控制面前端 bundle（实测 `200 / 98992B / text/javascript / md5=d5d90c04c42794817bbe3bb788560f9b`），并从中直接还原后台全部操作面与字段契约：

- `cardSecret` ×16：兑换凭证号/有效期/CVV 的**明文 reveal**、复制、重试（`data-card-secret*`）
- `providerKey` ×18：上游供应商 apiKey 的 reveal 与凭据表单（`data-provider-key-url` / `data-provider-credential-form`）
- `data-routing-funding-limit`：单任务资金上限 / 预留金额 / 目标扣款金额
- `proxy_password` ×2：代理网络密码
- `/task-events`、`/task-events/snapshot`：订单/任务实时流契约
- `/routing-v2/cards/{cardId}/delete`：卡片删除端点；另有卡池批量删除 / 批量策略 / 卡池排序
- `auditUrl` ×3：审计入口；`spaceCdkInventory`：CDK 库存

同目录 `/assets/admin-access.css`（200 / 5549B）另泄露独立「安全中心 + 管理员管理」页面的 UI 结构：TOTP 绑定与二维码（`.auth-code` / `.auth-qr` / `.auth-step` / `.auth-status`）、注册密钥（`.enrollment-secret`）、管理员增删（`.admin-list` / `.admin-create` / `.admin-row-actions`）。

**边界（必须写清）**：业务数据面仍全量 `302 → /login`（20+ 条对照路由 0B），本条属**控制面测绘泄露**，不是鉴权绕过，未读取任何后台业务数据。价值在于零成本还原后台全部操作面与字段名，把后续弱口令/会话攻击的收益直接放大到「登录即直达高价值操作入口」。

## 二、前置条件

- 零账号 / 零 Cookie / 零 Authorization / 零 Token / 零验证码。
- `curl` 必须 `--noproxy '*'` 直连（本机或平台 mitm 代理会改写/截断静态资源，是本类目标第一假阴性来源）。
- 桌面浏览器 UA（部分部署对默认 curl UA 返 302/403）。
- 串行 ≥1s，只读 GET。**不要**对 `/login` 做口令字典（锁死入口 = 毁掉后续验证路径）。

## 三、复现步骤

### 步骤 1：零 Cookie 拉取控制面 bundle（主判据）

```bash
H='https://<CDK Control 后台主机>'
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36'
curl -sS -k --noproxy '*' -A "$UA" -o app.js \
  -w '%{http_code} %{size_download} %{content_type}\n' \
  "$H/assets/app.js?v=<从 /login 页面 script src 取构建号，可省略>"
md5sum app.js
```

判据：`200` + `text/javascript` + 几十 KB~100KB。本次实测 `98992` 字节 / `md5=d5d90c04c42794817bbe3bb788560f9b`（构建号 `07bd36511fef36d1`）。长度与 hash 随构建轮换，**不要抄死值**。

### 步骤 2：关键控制面字段计数

```bash
grep -oE 'cardSecret|providerKey|auditUrl|spaceCdkInventory|funding-limit|proxy_password|task-events' app.js | sort | uniq -c
```

本次实测：

```
16 cardSecret
18 providerKey
 3 auditUrl
 1 spaceCdkInventory
 1 funding-limit
 2 proxy_password
 3 task-events
```

判据：`cardSecret` 与 `providerKey` 同时出现且计数 ≥1 ⇒ 该 bundle 属「卡源凭据 + 上游渠道凭据」双敏感控制面，不是普通商城前台。

### 步骤 3：还原后台操作面契约（data-* 全量抽取）

```bash
grep -oE 'data-[a-z0-9-]{3,40}' app.js | sort -u
grep -oE '/(routing|task-events)[a-zA-Z0-9_/${}.-]*' app.js | sort -u
```

本次实测命中（按语义分组）：

| 组 | 字段 |
|---|---|
| 兑换凭证明文 | `data-card-secret` / `data-card-secret-copy` / `data-card-secret-retry` / `data-card-secret-field` / `data-card-secret-loading` |
| 卡池批量删除 | `data-card-delete-bulk-form` / `data-card-delete-bulk-submit` / `data-card-admin-bulk-mutation` |
| 卡策略/排序 | `data-card-policy-form` / `data-card-policy-bulk-form` / `data-card-pool-sort` / `data-card-pool-global-sort` |
| 上游凭据 | `data-provider-key-url` / `data-provider-credential-form` |
| 资金/路由 | `data-routing-funding-limit` / `data-routing-policy-feedback` / `data-routing-distribution-mode` |
| 代理网络 | `data-network-fields` / `data-network-result` / `proxy_password` |
| 订单实时流 | `data-task-event-status` / `data-task-drawer` / `/task-events` / `/task-events/snapshot` |
| 订单通知 | `data-order-notification-host` / `data-order-sound-*` |

模板字面量可直接取到端点：

```js
`/routing-v2/cards/${encodeURIComponent(entry.cardId)}/delete`
```

判据：`data-card-secret*` + `data-provider-key-url` + `data-routing-funding-limit` 三组同时命中 ⇒「上游供应商 apiKey → 兑换凭证下发 → 资金扣款上限」整条资金链的操作面已全部还原。

### 步骤 4：同目录静态资源枚举（判定中间件放行策略）

```bash
for p in /assets/app.js /assets/theme.js /assets/styles.css /assets/admin-access.css /assets/admin-access.js /assets/app.js.map; do
  curl -sS -k --noproxy '*' -A "$UA" -o /dev/null -w "$p %{http_code} %{size_download}\n" "$H$p"
  sleep 1
done
```

本次实测：

```
/assets/app.js            200 98992
/assets/theme.js          200 538
/assets/styles.css        200 139062
/assets/admin-access.css  200 5549
/assets/admin-access.js   302 0     (location: /login)
/assets/app.js.map        302 0     (location: /login)
```

判据：同前缀下**部分文件名 200、部分 302** ⇒ 中间件放行集合是**显式文件名枚举**（白名单），不是前缀兜底。该结论直接给出白名单边界：换后缀/换路径属有限枚举，不要盲扫目录（`/assets/` 本身应 302/403，无目录列举）。

### 步骤 5：admin-access.css —— 独立安全中心/管理员管理 UI 泄露

```bash
curl -sS -k --noproxy '*' -A "$UA" -o admin-access.css "$H/assets/admin-access.css?v=<同页构建号>"
grep -oE '\.[a-zA-Z0-9_-]+' admin-access.css | sort -u
```

本次实测选择器（按页面归属）：

- 安全中心：`.security-profile` / `.security-tabs` / `.security-secret` / `.security-verify` / `.security-change`
- TOTP 绑定：`.auth-code` / `.auth-qr` / `.auth-step` / `.auth-status`
- 注册密钥：`.enrollment-secret`
- 管理员管理：`.admin-list` / `.admin-create` / `.admin-row-actions`

判据：`.auth-qr` + `.enrollment-secret` + `.admin-create` 同时出现 ⇒ 存在「TOTP 绑定 + 注册密钥 + 管理员增删」二次入口，可作为下一轮入口测绘素材。

### 步骤 6：阴性对照（必做，证明不是全站开放）

```bash
for U in /task-events /task-events/snapshot /admin-access /security-profile /admins /reset /password-reset /api /metrics /status; do
  curl -sS -k --noproxy '*' -A "$UA" -o /dev/null -w "$U %{http_code} %{size_download}\n" "$H$U"
  sleep 1
done
```

本次实测：全部 `302 / 0B / location: /login`。

判据：业务路由全 302、静态资源部分 200 ⇒ 泄露仅限静态资源内的接口契约，**不得**升级为「后台未授权访问」。

## 四、判据汇总表

| 观察 | 结论 |
|---|---|
| `/assets/app.js` 200 + text/javascript + 约 99KB | 控制面 bundle 零鉴权可读（已命中） |
| `cardSecret` / `providerKey` 同时出现且计数 ≥1 | 属卡源 + 上游凭据双敏感控制面 |
| `data-card-secret*` / `data-provider-key-url` / `data-routing-funding-limit` 三组齐全 | 资金链操作面（进货→下发→扣款）全量还原 |
| 同目录部分文件名 200、部分 302 | 中间件按显式文件名白名单放行 |
| `admin-access.css` 含 `.auth-qr` / `.enrollment-secret` / `.admin-create` | 存在独立 TOTP + 管理员管理入口 |
| 业务路由 20+ 条全 302→/login、0B | 业务数据面未开放，非鉴权绕过 |

## 五、常见失败原因

| 现象 | 原因 / 处理 |
|---|---|
| 000 / TLS 断连 / 响应被截断 | 走了本地或平台代理 → 加 `--noproxy '*'`，必要时 unset 全部 `*_proxy` |
| 连 `/assets/app.js` 也 302→/login | 目标版本已把该文件名收进中间件；换构建号或试同族静态文件名（本产品历史上 `theme.js`、`styles.css`、`admin-access.css` 均放行） |
| 200 但返回 HTML 壳 | SPA 兜底命中，不是真静态件；看 `content-type` 是否为 `text/javascript` / `text/css` |
| 拿到 JS 但 grep 不到 `cardSecret` | 构建已改名/分包（如 `cardSecretUrl`、`--card-secret`）；改用更宽正则 `[A-Za-z]*[Ss]ecret[A-Za-z]*`、`provider[A-Za-z]*[Kk]ey` 重扫 |
| 主包计数为 0 但页面确有敏感操作 | 主包只是壳，真实代码在异步 chunk；从 `index.html` 的 `<script src>` 与 bundle 内 chunk 映射表逐个拉取 |
| 403 / 000 且换出口仍不通 | 出口 IP 被拉黑或 CDN 边缘未回源；换出口或 `--resolve <host>:443:<源站IP>` 钉源站 |
| 把「能读 bundle」写成「后台未授权访问」 | 必须做步骤 6 阴性对照；业务面 302 时只能定级信息暴露 |

## 六、影响与边界

1. **零成本测绘**：无需任何凭据即可还原后台全部操作面、字段名与端点，省去全部逆向成本。
2. **精确指向资金链**：`providerKey`（上游渠道 apiKey）+ `cardSecret`（兑换凭证明文 reveal）+ `data-routing-funding-limit`（单任务资金上限/预留/目标扣款）三点，即「卡源进货 → 兑换凭证下发 → 资金扣款」完整链路的操作面。
3. **放大后续攻击**：与同站登录口无锁定/无限速叠加时，口令一旦命中即可直接定位这些高价值操作入口，无需摸索。
4. **二次入口线索**：`admin-access.css` 表明存在独立管理员管理与 TOTP 注册流程，是下一轮入口测绘的起点。
5. **边界**：未读取任何后台业务数据、未取得任何凭据；业务路由全 302。定级 medium（信息暴露 / 控制面测绘）。

## 七、修复建议

1. 把控制面 bundle 纳入会话中间件，或按需分包、登录后才下发；登录前只暴露登录页所需最小 JS。
2. 前端 bundle 不出现 `cardSecret` reveal、`providerKey` reveal、`funding-limit` 等敏感字段名与契约；敏感字段改为登录后从独立受控端点按需下发，服务端逐次鉴权。
3. 中间件放行清单改为「默认拒绝 + 显式枚举」，CI 加测试：遍历静态目录与路由表，断言除登录页必需资源外全部 302/401。
4. `admin-access.css` 与 `app.js.map` 一并收口；禁止 source map 公网可达。

## 八、复用提示

- 打「卡源 / 发卡 / 代充 / 兑换凭证」类目标，见到 `/assets/app.js`、`/admin.js`、`/manage/*.js` 一律先零 Cookie 拉一遍再 grep：`cardSecret|card[_-]?key|providerKey|apiKey|funding|limit|withdraw|balance|task-events`。
- 关键不只是「能读」，而是**判清哪些文件名被放行、哪些 302**——这直接给出中间件白名单边界，同族部署可秒定位。
- 同产品已归档条目及差异：`cdk-control-preauth-cookie-hmac-healthz-unauth` 聚焦同主机 `/healthz` 单点白名单旁路与 preauth Cookie 派生；`cdk-airdrop-topup-cdk-control-preauth-cookie-plaintext-admin` 聚焦另一部署的「未代理子域直连源站 + preauth Cookie 明文」。本条聚焦 `/assets/*` 静态白名单本身与控制面契约的全量抽取，不涉及 Cookie 解码或 DNS 定性，三条互补不重叠。