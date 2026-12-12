# 自研资金盘 SPA /goodDetails：认购条款由 URL query 伪造 + 下单 id 取自 URL

## 1. 结论

- 入口：`https://<TARGET>/index.html#/goodDetails?id=<任意>&title=<任意>&amount=<任意>&equity=<n>&integral=<n>&currency=<n>&day_income=<n>&cycle=<n>&dayValue=<n>&numberValue=<n>`
- 路由 `/goodDetails` **无 meta.requiresAuth**，未登录可直接渲染（run3 token=null 未跳登录）。
- 页面把 `route.query` 整体当作商品对象渲染：`xt.data = ht.query; zt.value.buy(ht.query, xt.index)`。
- 下单请求 `POST /api/invest/getbuy` body 仅 `{id, days, walletType}`：
  - `id` **原样取自 URL query**
  - `days` 取自页面本地档位（URL 的 `dayValue` 被 UI 覆盖）
  - `numberValue` 被显式覆盖为 `undefined`
  - 本构建支付密码弹层不可达，点「立即支付」即提交，body 不含 `payPassWord`
- 即：**展示条款（金额/分红/周期）与真实订单完全脱钩** → 链接作者可伪造任意条款页诱导付款（条款伪造 + 客户端参数篡改）。
- 后端是否按 id 计价、是否强制校验支付密码未在本轮验证 → 实际资金影响标记为「潜在」。

## 2. 静态判据

```bash
# 1) 取主包名（hash 随构建变，别写死）
curl -s https://<TARGET>/index.html | grep -oE 'src="[^"]*app\.[0-9a-f]+\.js"'

# 2) 主包里找路由定义，拿到该路由的 chunk 对
#    本例: {path:"/goodDetails", component:()=>Promise.all([i.e(3064),i.e(8487)])}，无 meta.requiresAuth
#    i.u 映射: 8487 -> js/8487.control channelda4da7.js, 3064 -> js/chunk-common.3e778ce7.js

# 3) 路由 chunk：页面数据源 = 路由 query
#    js/8487.control channelda4da7.js:
#      xt.data = ht.query
#      zt.value.buy(ht.query, xt.index)

# 4) 公共 chunk：下单参数组装
#    js/chunk-common.3e778ce7.js 模块 3242:
#      buy(e,n,t) -> s.value.buy({...e, dayValue:n, numberValue:t})
#      K(): { id: u.values.id, payPassWord, days: u.values.dayValue,
#             walletType: "ACCOUNT", number: u.values.numberValue }
#      -> POST /Invest/getBuy
```

命中两点即定性：**展示对象来自 query**、**下单 id 来自 query 且金额/分红/周期不在请求体**。

## 3. 动态复现（Playwright，零真实资金）

前置：
- Playwright + 系统 Chrome（示例 `/usr/bin/google-chrome`，headless）
- 需要 `page.route('**/*')`：把全部 `xhr/fetch` 与第三方主机请求记录后 `204` 阻断，只放行目标静态资源与本地宿主
- 无需 token；若要测登录态，仅需预置任意非空 `localStorage.token`（前端只判存在性）

```python
# 骨架
page.goto("https://<TARGET>/index.html#/goodDetails?"
          "id=999901&title=ZQPROBE&amount=0.01&equity=1&integral=1&currency=1"
          "&day_income=8888&cycle=999&dayValue=60&numberValue=777")
# 判据 A：页面出现「认购金额 0.01 USDT / 每天分红 8888 元 / 分红周期 999 自然日」，且 URL 未变成 #/login

# 点「确认」-> 收银台出现 -> 点「立即支付」，同时等 XHR
req = page.wait_for_request(lambda r: "/getbuy" in r.url.lower(), timeout=15000)
page.get_by_text("立即支付").click()
print(req.post_data)   # 期望: {"id":"999901","days":5,"walletType":"ACCOUNT"}
```

### 实测记录（本构建）

| run | URL query | 页面渲染 | 下单 body |
|---|---|---|---|
| 1 | `id=999901&amount=0.01&day_income=8888&cycle=999&dayValue=60&numberValue=777` | 认购金额 0.01 USDT / 每天分红 8888 元 / 分红周期 999 自然日；收银台「订单总额 ¥0.01」 | `{"id":"999901","days":5,"walletType":"ACCOUNT"}` |
| 2 | `id=ZQ-INJ-777&amount=0.02&dayValue=6&numberValue=888`，先点「15天」档再确认 | 同上按 URL 渲染 | `{"id":"ZQ-INJ-777","days":15,"walletType":"ACCOUNT"}` |
| 3 | 不预置 token，`id=999903&amount=0.01&day_income=8888&cycle=999` | 条款照常渲染，未跳登录 | — |

结论：
- `id` 可任意指定并原样进入请求；
- `dayValue` / `numberValue` 被 UI 覆盖（阴性对照成立）；
- 金额 / 分红 / 周期只存在于展示层，不参与下单。

## 4. 影响面与边界

- **可利用面（实锤）**：任意人构造链接，受害者打开即看到伪造的「0.01 USDT 认购、8888 元/天、999 天」等条款，按页面指引付款；页面展示与实际 `id` 标的脱钩。
- **未证面（潜在）**：后端是否按 `id` 计价、是否在服务端强校验支付密码/金额。若后端只认 `id`，则受害者以虚假条款买入任意标的；若后端有独立校验，则本条主要影响为钓鱼式条款伪造与客户端信任缺陷。
- 测试注意：所有 XHR/第三方主机必须 204 阻断，禁止真实提交支付。

## 5. 判负（常见失败原因）

1. 页面 `onMounted` 用详情接口覆盖了 query 字段 —— 先看有没有该详情请求。
2. 路由/全局 `beforeEach` 有 token 校验（本例仅判 `localStorage.token` 存在）。
3. 抓不到请求：收银台组件未挂载，或请求走 `fetch keepalive`；改用 `page.wait_for_request(/getbuy/i)` 并延长等待。
4. 页面不是同一构建：hash 文件名与路由 chunk 名每次构建都会变，按 `index.html` 引用重新取。