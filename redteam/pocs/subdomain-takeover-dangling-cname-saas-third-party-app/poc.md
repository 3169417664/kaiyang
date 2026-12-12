# 子域接管：悬空 CNAME 指向已释放 SaaS 端点 → 第三方应用顶替品牌子域

## 一、原理

品牌在历史上把某个子域（常见命名 `<app>.<saas-vendor>.<brand>.com` 或
`<app>-<brand>.<saas-vendor>.com`）CNAME 到第三方 SaaS 的托管端点。SaaS 上的
tenant/site 被删除或到期释放后，**DNS 记录仍留在品牌侧**，而该端点已可被任何人
重新注册。攻击者注册后，品牌域下的该主机就返回攻击者控制的内容。

与"域名到期被抢注"不同：品牌域本身没问题，坏的是**一条指向别人地盘、但没跟着下线的
DNS 记录**。

## 二、前置条件

- 只读、无需认证；目标前置 CDN（Cloudflare 等）不影响判定，但要确认出口真实。
- 需要拿到该子域的 DNS 记录（`dig`/DoH），否则无法区分"悬空接管"与"品牌正常采购 SaaS"。

## 三、复现步骤

### 1) DNS 取证（成因证据，必做）

```bash
dig +short CNAME ai.flagsmith.<brand>.com
dig +short ai.flagsmith.<brand>.com
# 或 DoH，避免本地 DNS 被劫持/fake-IP
curl -s "https://dns.google/resolve?name=ai.flagsmith.<brand>.com&type=CNAME"
curl -s "https://dns.google/resolve?name=ai.flagsmith.<brand>.com&type=A"
```

判读：
- CNAME 指向 `<tenant>.<saas-vendor>.com`，且该端点证书/WHOIS 归属不是品牌方 → 悬空候选；
- CNAME 目标已 NXDOMAIN → 悬空记录（dangling）；
- CNAME 目标仍是品牌方自有域 → 不是接管，停止。

### 2) 页面取证（确认"已被顶替"）

```bash
curl.exe -sS -k -D hdr.txt -o body.html \
  "https://ai.flagsmith.<brand>.com/" -H "User-Agent: Mozilla/5.0"

head -5 hdr.txt
grep -oiE '<title>[^<]*</title>|<meta[^>]*name="?author"?[^>]*>|<[a-z]+-[a-z]+-app>' body.html | head
grep -oiE 'connect-src[^;]*|https?://[a-z0-9.-]+|wss?://[a-z0-9.-]+' body.html hdr.txt | sort -u | head -30
```

三条判据同时成立才下结论：

| # | 判据 | 反例（不要当漏洞） |
|---|------|--------------------|
| a | HTTP **200** | 404/403/5xx 一律不算（403 可能是 CF 挑战） |
| b | title / author / 根组件名与品牌业务**完全无关**，整页无品牌内容 | SaaS 默认落地页但仍是品牌 tenant |
| c | CSP `connect-src`、静态资源、WebSocket 全部指向**同一个陌生第三方域** | 后端仍回调品牌自有 API |

### 3) 影响面判定（决定 severity 与报告口径）

```bash
# 主站是否下发父域 Cookie —— 决定接管子域能否读到品牌会话
curl.exe -sS -k -D - -o NUL "https://www.<brand>.com/" | grep -i '^set-cookie'
```

- `Domain=.<brand>.com` 且**非 HttpOnly** 的 Cookie（udid / 埋点 id / 会话类）：
  接管子域上的 JS 可读取 → 可升级为会话/身份相关风险；
- 只有 Host-only 或 HttpOnly（如 `__cf_bm`）：影响限于**钓鱼与品牌信任滥用**，
  不能宣称窃取会话。

同时扫同父域兄弟子域，看是否还有同类悬空记录（一次接管可横向）：

```bash
for s in $(cat subs.txt); do printf '%-50s ' "$s"; dig +short CNAME "$s" | head -1; done
```

### 4) claimable vs 已被顶替

- **已被顶替**：返回别人的应用 → 无法收回，只能通报品牌方删 DNS + 走下架/举报；
- **可被注册**（claimable）：返回 SaaS 的"站点不存在"默认页 → 可注册后放无害标记页自证，
  但**不要**在真实用户域上托管任何内容，仅做归属验证。

## 四、常见失败原因

1. 只看 HTTP 200，不看 DNS：把品牌合法采购的 SaaS 当成接管，报告被打回。
2. 把 Cloudflare 的 403/挑战页当成"已接管"（同区域兄弟子域常常就是 403）。
3. 把 SaaS 默认页（claimable）与"已被别人顶替"混为一谈，处置动作完全不同。
4. 本机 TUN/代理/fake-IP 把请求送错边缘节点：判定前先 `--noproxy '*'` 或确认真实出口。
5. 用 `https://<host>` 时 SNI 与 Host 不一致，拿到别的主机响应。

## 五、本条实测锚点（脱敏）

- 主机：`ai.flagsmith.<brand>.com`（asset_target 字段为原始主机）
- `GET /` → `HTTP/1.1 200 OK`、`Server: cloudflare`、`Content-Type: text/html; charset=UTF-8`、`Content-Length: 14026`
- 正文特征：`<title>Ajummanager (v5.0)</title>`、`<meta content="Ask Ajumma Corp." name="author">`、
  `<ajumma-app></ajumma-app>`、`<script src="./assets/coco/index.js">`
- CSP `connect-src` 指向外部第三方域（`coco.<third-party>` / `pool.<third-party>` / `wss://pool.<third-party>`）
- 同区域兄弟子域 `mobile.flagsmith.<brand>.com` → 403 Cloudflare（未受影响）
- 主站下发的 `udid` / `inudid` / `smd` / `invab` 均为 `domain=.<brand>.com`（→ Cookie 跨子域可读面成立）

## 六、遗留待补

- **本条未采集到 CNAME 原始记录**（材料只含 HTTP 层证据），成因"指向已释放 SaaS 端点"
  系按主机命名规律 + 第三方域名反推，后续复用时应先补 `dig CNAME` 作为定案证据。
- 未验证接管者是否能对该主机写入内容（只读判定，未做任何写/注册动作）。