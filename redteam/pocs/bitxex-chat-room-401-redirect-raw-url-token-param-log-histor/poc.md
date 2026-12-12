# BitXEX /chat-room/ 401 跳转把原始 URL 拼进 /auth/login?redirect= （未支持 token 参数落入日志/历史）

## 一、前置条件

- 零凭据：不需要账号、Cookie、Authorization。
- 浏览器可访问 `https://www.bitxex.cloud`（CF 边缘，或用 `--host-resolver-rules` / `--resolve` 直连源站 18.140.220.133 / 13.228.186.245 / 47.131.34.140 并保留 Host）。
- 必须跑 JS：`/chat-room/` 是 SPA，未登录时由前端判定 401 后改写 `location`，所以 curl 只能看到 200 空壳。

## 二、缺陷要点

- 应用真正支持的 token 通道是 `?token=` 和 `?access_token=`：inline 脚本把它们读入 `window.__CHAT_URL_TOKEN__`，随后 `history.replaceState` 把 URL 抹干净。
- 401 后跳转：`/auth/login?redirect=<encodeURIComponent(完整原始 URL)>`。
- 未支持的参数名（`?ticket=`、`?chatToken=`）与 `#fragment` 既不消费也不清洗 → 被原样编码进 `redirect` 查询串。
- 后果链条：原始票据随 `GET /auth/login?redirect=…` 进入服务端（nginx/ALB 访问日志），同时留在浏览器历史条目的 URL 中，地址栏也成为可直接复制/分享的 URL。
- fragment 的特殊性：`#token=...` 本来按规范不发给服务器；被编码进 `redirect` 查询后变成「会发给服务器」，这一点比 query 通道更值得记。

## 三、复现（Playwright，每通道独立 context）

```python
import sys, json, time
from urllib.parse import quote
from playwright.sync_api import sync_playwright

BASE   = sys.argv[1] if len(sys.argv) > 1 else "https://www.bitxex.cloud"
CANARY = sys.argv[2] if len(sys.argv) > 2 else "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJzdWIiOiJjYW5hcnkifQ.CANARY5988XYZ"

CHANNELS = {
    "q_ticket":    f"{BASE}/chat-room/?ticket={CANARY}",
    "q_chatToken": f"{BASE}/chat-room/?chatToken={CANARY}",
    "f_token":     f"{BASE}/chat-room/#token={CANARY}",
    "q_token":     f"{BASE}/chat-room/?token={CANARY}",        # 负对照
    "q_access_token": f"{BASE}/chat-room/?access_token={CANARY}",  # 负对照
}

results = {}

with sync_playwright() as p:
    browser = p.chromium.launch(headless=True, args=[
        "--host-resolver-rules=MAP www.bitxex.cloud 18.140.220.133",
        "--ignore-certificate-errors",
    ])
    for name, url in CHANNELS.items():
        ctx  = browser.new_context()
        page = ctx.new_page()
        reqs = []
        page.on("request", lambda r: reqs.append({
            "url": r.url, "method": r.method,
            "referer": r.headers.get("referer"), "rtype": r.resource_type,
        }))
        page.goto(url, wait_until="domcontentloaded", timeout=45000)
        time.sleep(11)                       # 等 SPA 完成 401 判定与 location 改写
        final = page.url
        hits  = [r for r in reqs if CANARY in json.dumps(r, ensure_ascii=False)]
        results[name] = {"final_url": final, "canary_in_final": CANARY in final, "req_hits": hits[:5]}
        ctx.close()
        print(json.dumps({name: results[name]}, ensure_ascii=False, indent=2))
    browser.close()
```

## 四、判据

成立（泄漏通道）：

```
最终 URL = https://www.bitxex.cloud/auth/login?redirect=https%3A%2F%2Fwww.bitxex.cloud%2Fchat-room%2F%3Fticket%3DeyJ...CANARY...
           且 decodeURIComponent(redirect) 中含 canary
```

对照（应用支持的通道，应被清洗）：

```
最终 URL = https://www.bitxex.cloud/auth/login?redirect=https%3A%2F%2Fwww.bitxex.cloud%2Fchat-room%2F
           不含 canary  → 说明清洗逻辑只覆盖 ?token= / ?access_token=
```

第三次判定（影响边界，必须做）：把每个 run 的全部跨源请求（URL / Referer / body / postMessage）grep canary。

- 命中 = 0，且 Referer 恒为 `https://www.bitxex.cloud/` → 不构成第三方外泄，severity 定 low。
- 命中 > 0 → 真实票据外泄，升 medium 以上。

实测第三方主机清单（用于对照，命中均为 0）：`cstaticdun.126.net`、`static.geetest.com`、`gcaptcha4.geetest.com`、`accounts.google.com`、`static.cloudflareinsights.com`、`vlink1common|t25xex.s3.ap-southeast-1.amazonaws.com`。

## 五、影响与定级理由

- 可获得：把「一次性/短期票据」这类本不该持久化的值写进服务端访问日志、浏览器历史、可复制的地址栏 URL。日志的可见面（运维、日志平台、WAF、CDN 回源日志）远大于预期持有者。
- 未构成：不向第三方外发（Referer 为 origin-only），也没有把有效会话变成可利用的越权。故 `low`。
- 何时应升档：若站点的 Referer 策略改成 full-URL、或新增把 `location.href` 上报的埋点/错误采集，则同样一条链路可直接变成 token 外泄。

## 六、失败常见原因

1. 只用 curl → 200 空壳，看不到跳转，误判不存在。
2. 观察窗 < 5s → SPA 还没改写完 location。
3. 带了登录态 Cookie → 不再 401，测不到该分支。
4. 前端版本更新：先在 chunk 里 grep `__CHAT_URL_TOKEN__`、`replaceState`、`redirect` 确认白名单范围；若所有 `*token*` 参数都被清洗，本条即失效。
5. 直接打源站时忘了 `Host: www.bitxex.cloud` 或 `--host-resolver-rules` → 落到默认 vhost，行为不一致。