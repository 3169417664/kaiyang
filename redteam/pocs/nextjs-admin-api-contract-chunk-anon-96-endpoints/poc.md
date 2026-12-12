# Next.js 后台 API 契约 chunk 匿名可下载 → 离线枚举全量 /api/admin 端点

> 同目标参考：kb#27714 讲的是**页面路由层**（/admin SPA 前端判权 + 19 个菜单路径）。
> 本条讲的是**API 定义层 chunk**：带方法/参数/请求头契约的 96 条端点蓝图。两者是同一目标的两份不同 chunk，互为补充，不重复。

## 一、结论

- `/admin` 是真实注册的后台 SPA 路由；页面引用的 API 定义层 chunk
  `/_next/static/chunks/900f982391b34b00.js` **零凭据可下载**（200 / `application/javascript` / 52253 B）。
- 该 chunk 内含统一取数封装与 base 常量：

  ```js
  var t = e.i(73891);
  let a = t.default.env.NEXT_PUBLIC_API_BASE || "/api";

  async function h(e, t = {}) {
    let r = { "Content-Type": "application/json", "X-Requested-With": "XMLHttpRequest", ...t.headers };
    let s = d();                                   // localStorage.getItem("session_token")
    s && (r["X-Session-Token"] = s);
    let n = u || await m();                        // getDeviceId()
    n && (r["X-Device-Id"] = n);
    let c = f();                                   // 一次性 Turnstile token
    c && (r["X-Turnstile-Token"] = c);
    let p = await fetch(`${a}${e}`, { ...t, headers: r, credentials: "include" });
    let g = p.headers.get("X-Session-Token");
    if (g && l(g)) l(g);                           // 响应回写 session_token
    ...
  }
  ```

- 因此**所有端点字符串都是相对 `/api` 的路径**：chunk 里写成 `/admin/xxx`，运行时拼成 `/api/admin/xxx`。
- 离线抽取得到 **153 条去重契约，其中 96 条落在 `/admin` 前缀**（其余 57 条为前台 `/api/**` 面，另有 1 条 `/upload/image`）。
- 方法分布：POST 63 / PUT 16 / GET 9 / DELETE 8。
- 高价值端点（直接点名，不用再猜）：
  - `GET /api/admin/redeem-logs/{id}/access-token` —— 兑换凭证 access_token **直读**
  - `GET /api/admin/redeem-logs/{id}/session` —— 兑换会话 **直读**
  - `POST /api/admin/users/{id}/balance/adjust` —— 余额调整（资金）
  - `POST /api/admin/orders/{id}/mark-paid` —— 手工标记已付（资金）
  - `POST /api/admin/card-keys/import | extract | generate | batch-query | batch-enable | batch-disable`
  - `POST|DELETE /api/admin/teamsp/api-key`、`POST|DELETE /api/admin/external-redeem/api-key`（上游凭据）
- **性质**：情报泄露（medium）。96 条全部仍受 `/api/admin/**` 鉴权门拦截，本步未读取任何后台数据。

## 二、前置条件

- 目标公网可达，**零账号 / 零 Cookie / 零 Token**；
- curl 8.x，必须 `-k --noproxy '*'` 直连（走本机/平台 mitm 代理会改写响应，造成 md5 与体积失真）；
- 离线分析需要 python3（可选，纯 grep 也能拿到路径清单）；
- 只读 GET，串行 ≥1.5 s。

## 三、复现步骤

### 1) 取后台壳页，确认匿名可达并收集 chunk 清单

```bash
H=https://<target>
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36'

curl -sS -k --noproxy '*' -A "$UA" -o admin.html \
     -w '[%{http_code} %{size_download}B]\n' "$H/admin"
# 本例：200 / 12056 B，HTML 内列出 17 个 /_next/static/*.js|css

grep -oE '/_next/static/chunks/[A-Za-z0-9._-]+\.js' admin.html | sort -u > chunks.txt
```

> 陷阱：`/admin` 的首屏 HTML 只引用一部分 chunk。**API 定义层常常是共享 chunk 或子路由 chunk**，
> 需要再枚举 `/admin/dashboard`、`/admin/orders`、`/admin/users` 等页面的 chunk 做并集（本例该 build 下 4 个页面专属 chunk 实测全部匿名 200）。

### 2) 下载 chunk，挑出 API 定义层

```bash
mkdir -p chunks
while read -r c; do
  f="chunks/$(basename "$c")"
  [ -s "$f" ] && continue
  curl -sS -k --noproxy '*' -A "$UA" -o "$f" -w "$(basename $c) %{http_code}|%{size_download}\n" "$H$c"
  sleep 1.5
done < chunks.txt

# 判据：命中 base 常量或 fetch 模板 ⇒ 就是 API 定义层
grep -lE 'NEXT_PUBLIC_API_BASE|fetch\(`\$\{a\}\$\{e\}`' chunks/*.js
```

本例命中 `chunks/900f982391b34b00.js`（52253 B，md5 `442ba7bce0eb0d64dff47f4dc7110728`；
hash 随构建变化，务必现取）。

### 3) 提取 base / 请求头契约（复现者最需要的鉴权信息）

```bash
grep -o 'NEXT_PUBLIC_API_BASE||"/api"' chunk.js
grep -o 'fetch(`\${a}\${e}`' chunk.js
grep -oE '"(X-[A-Za-z-]+)"' chunk.js | sort -u
# 本例：X-Session-Token / X-Device-Id / X-Turnstile-Token / X-Requested-With
```

会话载体：`localStorage.session_token` → 请求头 `X-Session-Token`（**不是** Cookie），
并同时带 `credentials: "include"`；服务端会在响应头回写新的 `X-Session-Token`（滑动续期）。
`X-Turnstile-Token` 是一次性消费（`f()` 取完即清空）。
⇒ 后续若要逐个探活，必须复刻这三个头，否则拿到的 401/403 不能归因于接口不存在。

### 4) 离线抽取全部契约（零 HTTP 请求）

```python
#!/usr/bin/env python3
import re, json

s = open('chunk.js', encoding='utf-8', errors='ignore').read()

calls = []
for m in re.finditer(r'\bh\(\s*([`"])((?:[^`"\\]|\\.)*?)\1', s):
    lit = m.group(2)
    ctx = s[m.end():m.end() + 240]
    meth = re.search(r'method\s*:\s*["\']([A-Z]+)["\']', ctx)
    pre  = s[max(0, m.start() - 80):m.start()]
    fn   = re.search(r'([A-Za-z_$][A-Za-z0-9_$]{1,40})\s*:\s*\(?[A-Za-z0-9_$,\s]*\)?\s*=>\s*$', pre)
    calls.append({
        'raw': lit,
        'norm': re.sub(r'\$\{[^}]*\}', '{X}', lit),
        'method': meth.group(1) if meth else 'GET',
        'fn': fn.group(1) if fn else '',
    })

seen, uniq = set(), []
for c in calls:
    k = (c['norm'].split('?')[0], c['method'])
    if k in seen: continue
    seen.add(k); uniq.append(c)

adm = [c for c in uniq if c['norm'].split('?')[0].startswith('/admin')]
print('total=%d admin=%d nonadmin=%d' % (len(uniq), len(adm), len(uniq) - len(adm)))
for c in sorted(adm, key=lambda x: x['norm']):
    print('[%-6s] %-62s fn=%s' % (c['method'], c['norm'], c['fn']))
json.dump({'admin': adm, 'nonadmin': [c for c in uniq if c not in adm]},
          open('contract.json', 'w'), ensure_ascii=False, indent=1)
```

本例输出：`total=153 admin=96`。

> ⚠ **方法字段会误标**：抽取器把「紧邻后 240 字符内出现的第一个 `method:`」当成该路径的方法。
> 当同一对象里 `getX`(GET) 后面紧跟 `updateX`(PUT) 时，GET 会被标成 PUT。
> 已知成对项：`/admin/risk-config`、`/admin/site-config`、`/admin/sessiontdata/settings`、
> `/admin/sessiontdata/categories`、`/admin/sessiontdata/products/{id}`、`/admin/users/{id}/discounts`、
> `/admin/risk/flagged-orders` —— 均为 **GET 读 + PUT 写** 两条，不能只按抽取结果判方法。
> 复核办法：回到源码按 `fn` 名搜 `h("路径"` 的字面量，看是否显式带 `{method:"..."}`。

### 5) 分类产出

- `path.startswith('/admin')` → 96 条，运行时为 `/api/admin/**`；
- 其余 57 条 → 前台 `/api/**` 面（`/auth/login|register|captcha`、`/orders`、`/cart`、`/products`、`/payment-channels` 等）；
- `/upload/image` 1 条（与后台图片上传共用）。

### 6) 边界确认（必做，决定定级）

用任意自建低权账号（role=USER）打「清单内一条 + 随机不存在一条」：

```bash
curl -sS -k --noproxy '*' -o a.json -w '%{http_code}|%{size_download}\n' \
     -H 'X-Session-Token: <USER会话>' "$H/api/admin/dashboard"
curl -sS -k --noproxy '*' -o b.json -w '%{http_code}|%{size_download}\n' \
     -H 'X-Session-Token: <USER会话>' "$H/api/admin/zz9f3a-r7k2"
md5sum a.json b.json
# 本例：两者均 403 | 42 B | {"code":10003,"message":"无权限访问"}，md5 逐字节相同
```

⇒ `/api/admin/**` 是**命名空间级角色门**，403 不代表该 handler 存在或不存在，
不能拿 403 做接口存在性证据（见 kb#29052 三态判据陷阱）。
本轮因此**只确认「契约泄露」这一层**，不外推为访问控制缺陷或数据泄露。

## 四、判据清单

1. `/admin` 返回 200 且不是 `_not-found` 外壳 → 后台是真实路由（基线做法见 kb#27714）；
2. 目标 chunk 匿名 `GET` 返回 200 + `application/javascript`，体积与线上一致；
3. chunk 内命中 `NEXT_PUBLIC_API_BASE||"/api"` 与 `fetch(\`${a}${e}\`)` 模板 → 确认是统一封装层，
   路径字面量全部是相对 `/api` 的；
4. 抽取结果中 `/admin` 前缀占比高（本例 96/153），且能以 `fn` 名对回业务语义
   （`getAccessToken` / `adjustBalance` / `markPaid`）→ 确认为后台 API 契约；
5. 同 chunk 内 `fetch(` 的实参**全部**是 `` `${a}${e}` `` 形式，无绝对 URL → 不存在绕开 `/api` 的第二后端；
6. 带低权会话打清单路径与随机路径响应逐字节同构 → 只算情报泄露，禁止写成后台沦陷；
7. 清单与实际 `/api/admin/**` 命中率抽查：任取 5 条只读 GET，若全部被鉴权门拦（401/403）
   而非 404 兜底 → 说明清单真实可用（404 才说明构建漂移或前缀判断错误）。

## 五、96 条 /api/admin 端点清单

> 说明：`{X}` 为 `${encodeURIComponent(id)}` 占位；`?{X}` 表示 URLSearchParams 序列化的 query；
> ⚠ 标记的 GET 因相邻 update 调用被误标为 PUT，实际应同时存在 GET 与 PUT。

**agent / 白名单 (5)**
```
POST   /admin/agents?{X}
POST   /admin/agents/totals?{X}
POST   /admin/agent-config/whitelist                        getWhitelist
PUT    /admin/agent-config/whitelist/{X}                    updateWhitelistItem
DELETE /admin/agent-config/whitelist/{X}                    removeWhitelist
```

**card-keys 卡密 (12)**
```
POST   /admin/card-keys/list?{X}
POST   /admin/card-keys/stock?{X}
POST   /admin/card-keys/by-order/{X}                        getByOrder
POST   /admin/card-keys/import                              import
POST   /admin/card-keys/extract                             extract
POST   /admin/card-keys/generate                            generate
POST   /admin/card-keys/import-batches?{X}
POST   /admin/card-keys/{X}/invalidate                      invalidate
POST   /admin/card-keys/batch-invalidate?{X}
POST   /admin/card-keys/batch-query                         batchQuery
POST   /admin/card-keys/batch-disable                       batchDisable
POST   /admin/card-keys/batch-enable                        batchEnable
```

**categories / dashboard / 配置 (9)**
```
POST   /admin/categories                                    getList
PUT    /admin/categories/{X}                                update
DELETE /admin/categories/{X}                                delete
GET    /admin/dashboard                                     getStats
POST   /admin/dashboard/hourly?{X}
POST   /admin/dashboard/sales-trend?{X}
PUT    /admin/site-config                                   get ⚠(GET+PUT)
POST   /admin/site-config/maintenance                       toggleMaintenance
GET    /admin/price-protection-claims?{X}
```

**上游 / 外部兑换凭据 (6)**
```
POST   /admin/external-redeem/api-key                       getApiKeyStatus
POST   /admin/external-redeem/api-key/generate              generateApiKey
DELETE /admin/external-redeem/api-key                       deleteApiKey
POST   /admin/teamsp/api-key                                getApiKeyStatus
POST   /admin/teamsp/api-key/generate                       generateApiKey
DELETE /admin/teamsp/api-key                                deleteApiKey
```

**orders / refunds / txid / 资金 (10)**
```
POST   /admin/orders?{X}
POST   /admin/orders/{X}                                    getDetail
POST   /admin/orders/{X}/mark-paid                          markPaid          ← 资金
POST   /admin/refunds?{X}
POST   /admin/refunds/{X}                                   getDetail
POST   /admin/refunds/{X}/confirm                           confirm
POST   /admin/refunds/{X}/reject                            reject
POST   /admin/txid-reviews?{X}
POST   /admin/txid-reviews/{X}/approve                      approve
POST   /admin/txid-reviews/{X}/reject                       reject
```

**payment-channels / popups / risk (8)**
```
POST   /admin/payment-channels                              getList
PUT    /admin/payment-channels/{X}                          update
DELETE /admin/payment-channels/{X}                          delete
POST   /admin/popups?{X}
PUT    /admin/popups/{X}                                    update
DELETE /admin/popups/{X}                                    remove
PUT    /admin/popups/{X}/enabled                            toggle
PUT    /admin/risk-config                                   getConfig ⚠(GET+PUT)
PUT    /admin/risk/flagged-orders?{X}                       getFlaggedOrders ⚠(GET)
```

**products / 规格 / 批发价 (11)**
```
POST   /admin/products?{X}
POST   /admin/products/{X}                                  getDetail
PUT    /admin/products/{X}                                  update
DELETE /admin/products/{X}                                  delete
POST   /admin/products/{X}/specs                            getSpecs
PUT    /admin/products/{X}/specs/{X}                        updateSpec
DELETE /admin/products/{X}/specs/{X}                        deleteSpec
POST   /admin/products/{X}/lead-tracking?{X}
POST   /admin/products/{X}/price-protection-impact?{X}
POST   /admin/products/{X}/wholesale-rules
POST   /admin/products/{X}/wholesale-rules/price-protection-impact
```

**redeem-logs 兑换日志（★ 兑换凭证直读面）(4)**
```
GET    /admin/redeem-logs?{X}
GET    /admin/redeem-logs/{X}                               getDetail
GET    /admin/redeem-logs/{X}/access-token                  getAccessToken   ← 凭证直读
GET    /admin/redeem-logs/{X}/session                       getSession       ← 会话直读
```

**sessiontdata（上游数据源）(14)**
```
PUT    /admin/sessiontdata/settings                         getSettings ⚠(GET+PUT)
PUT    /admin/sessiontdata/categories                       listImportedCategories ⚠(GET)
PUT    /admin/sessiontdata/categories/{X}/sync              setCategorySync
POST   /admin/sessiontdata/categories/{X}/sync-now          syncCategoryNow
POST   /admin/sessiontdata/products                         createProduct
PUT    /admin/sessiontdata/products/{X}                     getProduct ⚠(GET)
POST   /admin/sessiontdata/purchases?{X}                    listPurchases
POST   /admin/sessiontdata/purchases/rehearsal              rehearse
POST   /admin/sessiontdata/purchases/{X}/retry              retryPurchase
POST   /admin/sessiontdata/purchases/{X}/mark-bought        markBought
POST   /admin/sessiontdata/purchases/{X}/redownload         redownload
POST   /admin/sessiontdata/purchases/{X}/cancel-refund      cancelAndRefund
POST   /admin/sessiontdata/upstream-categories              listUpstreamCategories
POST   /admin/sessiontdata/upstream-categories/{X}/goods    listUpstreamGoods
```

**users（含资金调整）(14)**
```
POST   /admin/users?{X}
POST   /admin/users/totals?{X}
POST   /admin/users/{X}                                     getDetail
POST   /admin/users/{X}/toggle                              toggleStatus
POST   /admin/users/{X}/agent-toggle                        toggleAgent
POST   /admin/users/{X}/balance/adjust                      adjustBalance     ← 资金
GET    /admin/users/{X}/balance/transactions?{X}
PUT    /admin/users/{X}/discounts                           getDiscounts ⚠(GET+PUT)
PUT    /admin/users/{X}/remark                              setRemark
POST   /admin/users/{X}/key-assets                          （路径含可变 query 拼接）
GET    /admin/users/{X}/key-assets/categories               getCategories
GET    /admin/users/{X}/key-assets/summary
POST   /admin/users/{X}/key-assets/status                   updateStatus
POST   /admin/users/{X}/key-assets/{X}                      getDetail
```

**其他 (3)**
```
POST   /admin/operation-logs?{X}
POST   /admin/swap-records?{X}
```

（合计 96 条；与 `contract.json` 的 `admin` 数组逐条对应。）

## 六、常见失败原因

1. **抄死 chunk 名**：`/_next/static/chunks/<hash>.js` 每次构建都变，必须从当前 `/admin` HTML 现取；
2. **只抓首页 chunk**：API 定义层常被打进共享/页面 chunk，需把 `/admin/*` 各子路由的 chunk 做并集；
3. **走 mitm 代理**：响应被改写或截断，导致体积/md5 与线上不符 → 假阴性；一律 `--noproxy '*'`；
4. **把 403 当接口存在性证据**：`/api/admin/**` 是命名空间级角色门，随机子路径也返回同构 403（kb#29052）；
5. **把契约泄露写成数据泄露**：本步零数据读取，定级只能是 info-leak；
6. **方法字段照抄**：GET/PUT 成对项会被误标成 PUT，需按 `fn` 名回源码核对；
7. **漏掉请求头契约**：只记路径不记 `X-Session-Token` / `X-Device-Id` / `X-Turnstile-Token`，
   后续探活时会因为缺头拿到大量无效 401/403，错误归因为「接口不存在」。

## 七、边界与证伪条件

- 全程零 Cookie / 零 Token / 零写操作，未读取任何后台数据；
- 96 条全部落在 `/api/admin/**` 前缀级角色门内（USER 态 403 / 42 B / code 10003），
  与随机不存在子路径响应逐字节同构 ⇒ **不构成访问控制缺陷**；
- 若某条端点在不带凭据时返回 200 + 业务数据，则升级为 unauthorized / 数据访问控制类，需另立条目；
- 若 chunk 内出现第二个 base 常量或 `fetch("https://...")` 绝对 URL，则「只有 /api 一个后端」的判断不成立，
  需重新测绘第二后端。

## 八、修复建议

1. 后台 SPA 与公开前台分开部署（子域 / 独立构建），管理端 chunk 走鉴权后再下发；
2. 至少不要把所有端点字符串集中打成一个可直接下载的契约层 chunk——按路由动态加载并做构建期裁剪；
3. 契约泄露本身不致命，**真正的风险在这些端点背后的鉴权实现**：优先复核
   `redeem-logs/{id}/access-token|session`（凭证直读）与 `users/{id}/balance/adjust`、`orders/{id}/mark-paid`（资金）
   在服务端是否做了角色 + 归属双重校验；
4. 若前端依赖 `X-Session-Token` 头，服务端需同时校验来源与设备指纹，避免头被离线复刻后直接复用。