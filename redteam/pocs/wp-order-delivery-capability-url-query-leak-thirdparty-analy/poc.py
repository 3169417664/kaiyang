# 订单交付页能力型 URL → 第三方埋点外发（订单号 + 订单密钥）

## 0. 漏洞形态
```
GET /order-delivery/?i=<ORDER_ID>&c=<ORDER_KEY>     # c 即 WooCommerce order_key（wc_order_xxx）
  -> 302 /auth/?next=%2Forder-delivery%2F%3Fi%3D...%26c%3D...&auth_source=order_delivery
  -> 200 登录页，JS 埋点把 location.href 上报给第三方
```
任何持有该 URL 的人即可访问交付接口，因此 `c` 是凭据；它被写进第三方日志 = capability URL 泄露。

## 1. 前置条件
- 交付页允许匿名访问（302 到登录页也行，因为 next 参数保留了完整查询串）。
- 埋点由浏览器 JS 发起 → **必须真实浏览器**（Playwright/Selenium），curl/requests 抓不到。
- 本机/容器有系统代理时，显式把 Playwright 的 proxy 指向记录代理，便于留存第三方请求原文。
- 只用哑值（i=1&c=zz-dummy），不触碰任何真实订单。

## 2. 复现脚本（Playwright）
```python
#!/usr/bin/env python3
# order_delivery_thirdparty_leak.py
# 用法: python3 order_delivery_thirdparty_leak.py "https://<HOST>/order-delivery/?i=1&c=zz-dummy" [proxy]
import sys, json, time, re
from urllib.parse import unquote
from playwright.sync_api import sync_playwright

TARGET = sys.argv[1]
PROXY  = sys.argv[2] if len(sys.argv) > 2 else None   # 例: http://127.0.0.1:21101
WAIT   = 14                                            # 埋点通常 1-8s 内发完，留足余量
UA     = ("Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 "
          "(KHTML, like Gecko) Chrome/158.0.0.0 Safari/537.36")

hits, allreq = [], []

def sniff(scope_hint, req):
    url, body, ref = req.url, req.post_data, req.headers.get("referer")
    allreq.append({"url": url, "body": body, "referer": ref})
    blob = (url or "") + " " + (body or "")
    dec  = unquote(unquote(blob))                      # 埋点常 double-encode
    if "i=1" in dec and "c=zz-dummy" in dec:
        hits.append({"sink": scope_hint, "url": url, "body": body, "referer": ref})

with sync_playwright() as p:
    b = p.chromium.launch(headless=True,
                          args=["--no-sandbox", "--disable-blink-features=AutomationControlled"])
    ctx = b.new_context(user_agent=UA, viewport={"width": 1366, "height": 900},
                        proxy={"server": PROXY} if PROXY else None)
    page = ctx.new_page()
    page.on("request",  lambda r: sniff("request", r))
    page.on("response", lambda r: None)

    resp = page.goto(TARGET, wait_until="domcontentloaded", timeout=60000)
    print("[*] final url :", page.url)
    print("[*] status    :", resp.status if resp else "?")
    time.sleep(WAIT)

    # 可选：主动点一次同意按钮（CMP 存在时否则埋点不发包）
    for sel in ["text=Accept", "text=Accept All", "button:has-text('Accept')",
                "#onetrust-accept-btn-handler", "text=同意"]:
        try:
            page.click(sel, timeout=1500); time.sleep(WAIT); break
        except Exception:
            pass

    ctx.close(); b.close()

print("\n=== HITS (URL/body 含 i 与 c) ===")
for h in hits:
    print(json.dumps(h, ensure_ascii=False)[:1200])
print("\n=== 跨域 Referer 对照 ===")
orseen = {}
for r in allreq:
    if r["url"].startswith("http") and r["referer"]:
        orseen.setdefault(r["referer"], 0)
        orseen[r["referer"]] += 1
for k, v in orseen.items():
    print(f"{v:4d}  {k}")
print("\nRESULT:", "VULN" if hits else "NO-HIT（检查 CMP/等待时间/是否需要点击）")
```

## 3. 判据（按硬度排序）
| 通道 | 观察点 | 本例实测 |
|---|---|---|
| Putler | `POST https://st.putler.com/api/event` → 202，body `{"n":"pageview","u":"<完整 URL>"}` | 单层 urldecode 即得 i 与 c |
| StatCounter | `GET https://c.statcounter.com/t.php?sc_project=...&u=<多层编码 URL>` → 200 | `java=1` 走 XHR，元素 referrerPolicy 不生效 |
| Google Ads / DoubleClick | `dl=` / `url=` 参数；`google.com/ccm/collect`、`googleads.g.doubleclick.net/pagead/viewthroughconversion/<id>/`、`google.com/pagead/1p-user-list/<id>/`（含地域域如 google.com.br） | 全部携带同一 URL |
| 第一方 GA4（SSGTM） | `GET /va3k/ag/g/c?...&dl=<完整 URL>`，服务端再转交 Google | 即使不直连 Google 也存在 |
| 自建 Sentry | `POST https://apm.<主域>/api/7/envelope/?sentry_key=<REDACTED>`，transaction 里 `"request":{"url":"<完整 URL>"}` | 订单 URL 长期留存 |
| 阴性对照 | 所有跨域请求 `Referer: https://<主域>/`（origin-only） | 证明泄露源是查询参数，不是 Referer |

## 4. 失败/误判排查
- 只有 curl 结果 → 必然看不到，埋点是 JS 发的。
- 看到 302 但没有第三方请求 → 同意管理未放行（先点同意）、被广告拦截、或埋点脚本 404。
- 第三方请求存在但 URL 里没有 i/c → 页面在 beacon 前 `history.replaceState`/`pushState` 清掉了查询串，或框架路由把它转成了 fragment；此时结论不成立。
- Sentry 无事件 → 采样率 0 或 tunnel 域名不同，换抓 GA4/Putler 任一通道即可。
- 出口被 WAF 挑战 → 只拿到 challenge 页，没有任何埋点；换住宅出口或真实浏览器通道。
- 判否条件：真实浏览器下所有第三方请求的 URL/body 均不含 i/c（或仅含 origin），则同型结论在本站不成立。

## 5. 修复建议（给复现者的判断依据）
- 交付页改成 POST + 一次性短期 token，或把 order_key 放 Cookie/服务端 session，不出现在 URL。
- 埋点上报前对 `location.href` 做查询串剥离（自定义 `page_location` 只保留 origin+path）。
- 交付页加 `Referrer-Policy: no-referrer`（本例已无效，因为泄露通道不是 Referer）。
- 第三方接入走第一方中继并对参数做白名单，别把整条 URL 透传。