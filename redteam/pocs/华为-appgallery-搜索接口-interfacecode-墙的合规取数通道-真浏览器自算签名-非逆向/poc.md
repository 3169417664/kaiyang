# 华为 AppGallery 搜索取数：真浏览器自算 interfacecode

## 现象
- `GET https://web-drcn.hispace.dbankcloud.cn/uowap/index?method=internal.getTabDetail&serviceType=20&reqPageNum=1&uri=searchApp%7C<kw>&maxResults=25`（或 web-dre / /edge/ 前缀）→ HTTP 403，体：
  `{"rtnCode":1002,"rtnDesc":"InterfaceCode Verification failed."}`
- 页面 `https://appgallery.huawei.com/search/<kw>` 是 3 KB 纯 SPA 壳，结果只来自 XHR。
- 必需请求头：`identity-id: <32hex>` + `interface-code: <JWT>.<13位毫秒时间戳>`；另有 `origin: https://appgallery.huawei.com`、`referer: https://appgallery.huawei.com/`。
- interface-code 的 JWT payload 原文示例：
  `{"iat":1794380817,"exp":1794381717,"jti":"dfca60d6-4c5c-4987-9f28-ef58447bd78a","sub":"auth","username":"08986197324e49a9893a49d4c98328a1"}`（username == identity-id，有效期 900 s）

## 办法
1. 独立 profile 起无头 Chrome（不复用共享 CDP profile），代理用能连通 dbankcdn 的出口：
```python
ctx = p.chromium.launch_persistent_context(
    prof, headless=True, executable_path="/usr/bin/google-chrome",
    proxy={"server":"http://127.0.0.1:21137","username":"artex","password":"<pass>"},
    ignore_https_errors=True, locale="zh-CN",
    args=["--no-sandbox","--disable-dev-shm-usage","--disable-gpu"])
page = ctx.pages[0]
page.on("request", lambda r: dump(r.method, r.url, dict(r.headers), r.post_data))
page.on("response", lambda r: dump_body(r))   # xhr/fetch/document 取 r.body()
page.goto("https://appgallery.huawei.com/search/" + quote(kw), wait_until="load")
page.wait_for_load_state("networkidle"); time.sleep(5)
```
2. 命中 `uowap/index?method=internal.getTabDetail` 的响应即搜索结果，字段：
   顶层 `rtnCode / count / totalPages / hasNextPage / isSupSearch`；
   `layoutData[i].dataList[j]` 内 `name / package / appid / detailId / appVersionName / versionCode / size / sizeDesc / md5 / kindName / logSource`。
3. 列表页 `downurl=None`；要 APK 直链需再进详情页（`detailId` 或 `https://appgallery.huawei.com/app/<appid>`）。

## 判读要点
- `count` 是模糊命中总数，`logSource: "searchApp|<kw>"` 是关键词回显，**不是**命中该 App 的证明；必须看 `dataList[].name`。
- 精确名搜索时若该 App 存在应排首位（如搜「淘宝」首条即 `淘宝`），可用作阳性对照。
- 分页：`reqPageNum=2`；页面 DOM 无「加载更多」控件，翻页需另发带新签名的请求。

## 踩过的坑
- 共享 CDP 实例：`Browser is already in use ... use --isolated` → 用独立 user-data-dir。
- 某出口对 `appportal-dre.dbankcdn.com//static/agweb/.../js/*.js` 返回 `net::ERR_CONNECTION_CLOSED`，SPA 起不来 → 永远无签名；换出口（本例 21137 正常，另一出口 8788 失败）。
- 不要逆 interfacecode 算法：让 SPA 自己签，最省事也最稳。