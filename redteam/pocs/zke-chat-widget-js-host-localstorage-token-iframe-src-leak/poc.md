# NexusOps 客服 widget.js 把宿主页同源 token 明文拼进 chat.zke.com iframe URL

## 0) 结论与适用范围
官方客服加载器 `https://chat.zke.com/widget.js`（chat / support / monday 三个宿主提供同一份文件，md5 `32143aea…`）被任何站点以 `<script src>` 引入后，会从**宿主页自身**取 token，并明文拼进创建 iframe 的 URL 查询串：

```
https://chat.zke.com/?lang=…&hostUrl=…&hostTitle=…&token=<宿主页凭据>
```

即：宿主站点的同源凭据被静默送到客服域名。泄露面包括 iframe src（宿主站任意 JS 可读 `document.querySelector('iframe').src`）、客服侧 nginx access log、浏览器历史与 Performance 记录。

## 1) 源码判据（静态，1 个请求）
```bash
curl -sS --noproxy '*' https://chat.zke.com/widget.js -o widget_now.js
md5sum widget_now.js          # 指纹：32143aeaa3a5621bf151b7e64309534d
grep -nE "initialToken|NEXUS_(PORTAL|CUSTOMER)_TOKEN|nexus_(portal|customer)_token|getItem\('token'\)|query.push\('token=" widget_now.js
```

关键片段：
```js
var initialToken = window.NEXUS_PORTAL_TOKEN
                || window.NEXUS_CUSTOMER_TOKEN
                || localStorage.getItem('nexus_portal_token')
                || localStorage.getItem('nexus_customer_token')
                || localStorage.getItem('token');
if (initialToken) { query.push('token=' + encodeURIComponent(initialToken)); }
// …iframe.src = chatUrl;
```

取值顺序即优先级：window 全局变量优先于 localStorage；`nexus_portal_token` 优先于 `nexus_customer_token`，`token` 最后兜底。

## 2) 动态复现（自控页 + 自控 canary，零真实凭据）
### 2.1 自控宿主页
起一个真正的 http 源（**不要用 file://**，file:// 下 localStorage 行为不可信）：

```
http://127.0.0.1:<PORT>/embed.html
```

```html
<html><body>
<!-- 模拟第三方宿主站：只写自控 canary -->
<script>
  localStorage.setItem('nexus_portal_token', '<CANARY_PORTAL>');
  localStorage.setItem('token', '<CANARY_HOST>');
  window.NEXUS_CHAT_URL = 'https://chat.zke.com';
</script>
<script src="https://chat.zke.com/widget.js"></script>
</body></html>
```

### 2.2 读取 widget 创建的 iframe
Playwright（Chromium，headful 或 headless 均可）：

```python
import asyncio
from playwright.async_api import async_playwright

async def main():
    async with async_playwright() as p:
        b = await p.chromium.launch()
        pg = await b.new_page()
        await pg.goto("http://127.0.0.1:<PORT>/embed.html", wait_until="networkidle")
        srcs = await pg.evaluate(
            "() => Array.from(document.querySelectorAll('iframe')).map(f => f.src)")
        print(srcs)
        await b.close()

asyncio.run(main())
```

期望输出（节选）：

```
https://chat.zke.com/?lang=en_US&color=%232862ff&primaryColor=%232862ff&icon=modern_chat&corner=rounded&theme=solid&anim=pulse&hostUrl=http%3A%2F%2F127.0.0.1%3A%3CPORT%3E%2Fembed.html&hostTitle=…&token=<CANARY_PORTAL>
```

`token=` 的值与写入的 `<CANARY_PORTAL>` 逐字相等 → 成立。

## 3) 优先级与负对照（必做，防误报）
| 自控页写入 | 期望 iframe.src |
|---|---|
| 只写 `localStorage.token = <CANARY_HOST>` | `…&token=<CANARY_HOST>` |
| 只写 `localStorage.nexus_portal_token = <CANARY_PORTAL>` | `…&token=<CANARY_PORTAL>` |
| 同时写两者 | `…&token=<CANARY_PORTAL>`（portal 优先） |
| 都不写 / 值清空 | 无 `token=` 参数 |
| 设 `window.NEXUS_PORTAL_TOKEN = <CANARY_WIN>` 后再注入 widget script | `…&token=<CANARY_WIN>` |

任一行与期望不符（尤其"写入 A 却送出 B"或"未写却出现 token"）→ 结论不成立。

## 4) 失败常见原因
1. **用 `file://` 打开自控页**：localStorage/源行为异常，widget 取不到值 → 必须用 http(s) 自控源。
2. **写 localStorage 的时机晚于 widget 加载**：widget 只在初始化时取一次值；必须先写存储 / 先设 `window.NEXUS_*_TOKEN`，再插入 `<script src="…/widget.js">`。
3. **CSP 阻断**：宿主页 CSP 禁止外部 script 或 frame-src 不含 `https://chat.zke.com` → 检查 console 与 network，请求根本没发出时不构成泄露但也不能据此证否。
4. **代理/中间层**：curl 抓 widget.js 时若本机有系统代理/TUN，加 `--noproxy '*'`，否则可能拿到代理页导致源码判据假阳性/假阴性。
5. **拿错文件**：确认取的是 `/widget.js`（加载器），不是门户 SPA 的 `/assets/mobile-*.js`（后者是 postMessage 监听逻辑）。

## 5) 目标自身也在用该 widget（放大面）
zke 自家前端页面同样动态加载该加载器：
```js
window.NEXUS_CHAT_URL = 'https://chat.zke.com/' + currentLang + '/chat';
script.src = 'https://chat.zke.com/widget.js';
```
落在 www 前端产物 `i1491/base_fe.html`、`i493/pubinfo.html` 中。因此同一机制会把 www 等宿主页 localStorage 里的 token 送进客服域名。

## 6) 同机制的反向放大（同源，另行评估）
iframe 内的客服应用会把收到的 token 写入其自身 localStorage 的 `nexus_portal_token`，并以
`{type:'NEXUS_AUTH_SUCCESS', token:<值>}` postMessage 到 `'*'` 父窗口；宿主站任意 JS 可直接监听读取该值。该链路与本文档同源，但利用方向（iframe→宿主）不同，未在本条单独定级。

## 7) 与既有条目的区别
- 既有 `nexusops-portal-postmessage-noorigin-token-session-fixation`：**入站**，跨源 postMessage 让 iframe 覆写 `nexus_portal_token`（会话固定）。
- 本条：**出站**，widget.js 主动读取宿主页凭据并明文写进 URL 查询串。二者的 sink 与受害者角色不同，不重复。

## 8) 影响与修复建议（供报告引用）
- 影响：任何嵌入该 widget 的第三方站点（以及 zke 自家页面）若用 `token` / `nexus_customer_token` / `nexus_portal_token` 这些常见键存会话令牌，令牌会被发往客服域并落入服务端日志、URL 历史。
- 修复：不要在 URL 里传 token；改用 postMessage 握手 + 同源校验，或后端一次性短时票据（不带用户会话凭据）；同时把 token 键名与宿主站命名空间隔离。