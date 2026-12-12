# BlockBeats /inclusionid/:id?target= 开放重定向

## 前置条件

- 目标：`https://www.theblockbeats.info`（Nuxt SSR + SPA 水合）
- 无需登录、无需会话、无需 Cookie
- 验证第 2 步需要真实浏览器（headless Chrome + CDP 即可）；CDN/代理可能缓存，加随机参数破缓存

## 1) 代码定位（判定入口）

线上 chunk：`/_nuxt/inclusionid/_id.<hash>.js`（本次为 `_id.ca34d48.js`）

```js
// asyncData：query.target 直接成为页面数据
asyncData(e){ ... t.route.query.target ... return { url: e } }
// 点击行为：无白名单
onHref: function(){ window.location.href = this.url }
// SSR 渲染：target 直接进 href
render: <a attrs:{ href: t.url }> ... </a>  +  .inclusion-btm-btn @click=onHref
```

路由注册见 `/_nuxt/runtime.<hash>.js`：`"pages/inclusionid/_id"` 与 `"pages/_lang/inclusionid/_id"`（即 `/:lang/inclusionid/:id` 同样可用）。

## 2) 服务端回显验证（curl，只证明不转义、算必要条件）

```bash
curl -sS --noproxy '*' 'https://<HOST>/inclusionid/1234?target=https://example.com' | grep -o '<a href="[^"]*"'
# → <a href="https://example.com"

curl -sS --noproxy '*' 'https://<HOST>/inclusionid/1234?target=//example.com' | grep -o '<a href="[^"]*"'
# → <a href="//example.com"        （协议相对同样生效）

curl -sS --noproxy '*' 'https://<HOST>/inclusionid/1234?target=https%3A%2F%2Fexample.com'
# → 同样直出（URL 编码不影响）
```

响应体内同时可见 `__NUXT__.data=[{url:"https:\u002F\u002Fexample.com"}]`，即数据层也被污染。

## 3) 真实浏览器验证（唯一成功判据：顶层导航到外域）

```python
# CDP：Page.navigate -> Runtime.evaluate(document.querySelector('.inclusion-intro a').click())
# 8 秒后读 location.href / document.title
# 结果：location.href = "https://example.com/" ; title = "Example Domain" ; host = example.com
# 原 host = www.theblockbeats.info
```

也可点击页面按钮：`.inclusion-btm-btn`（文本“访问”）走 `@click=onHref`，同样 `window.location.href = this.url`。

## 4) 判据

- **成立**：`<a href>` 是攻击者指定的绝对/协议相对 URL，且浏览器点击后 `location.href` 的 host 变为外域。
- 仅 curl 200 或仅看到 href 不算最终判据（需浏览器确认可点击/可导航）。
- 无关路径对照：不带 `target` 时页面正常、链接为空或不渲染。

## 5) 失败时的常见原因

- 路由写错（必须是 `/inclusionid/<id>`，或带语言段 `/<lang>/inclusionid/<id>`），其它路径无此逻辑
- 用纯 requests 抓取器“点击”按钮 → 不执行 JS，永远看不到跳转
- 参数名写错（是 `target`，不是 `url`/`redirect`）
- 撞上 CDN 缓存 → 加 `&_=<rand>` 或换 id

## 6) 影响与边界

- 影响：品牌域下的站内链接可被改造成通往任意外站的跳板（钓鱼页收集凭据、恶意软件下载、OAuth/支付类欺骗）。当前仅证明导航跳转，未获得脚本执行（`javascript:` 方案未在本次验证中成立，需单独评估 CSP/水合行为）。
- 无凭据外泄路径：跳转本身不泄露 cookie（跨域）。

## 7) 修复要点

1. `target` 只允许同域相对路径（或严格 host 白名单 + 仅 http/https）
2. 客户端跳转前再校验一次（不要只依赖 SSR 侧）
3. 对 `javascript:` / `data:` / `//host` / userinfo（`https://good.com@evil.com`）等变体做统一解析与拒绝