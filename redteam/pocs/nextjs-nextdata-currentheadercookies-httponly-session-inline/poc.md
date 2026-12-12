# SSR 把整条 Cookie 头（含 HttpOnly 会话签名 Cookie）内联进 __NEXT_DATA__

## 1. 缺陷本质

服务端渲染需要身份的页面时，把**客户端提交的整条 Cookie 请求头字符串**原样写进
`<script id="__NEXT_DATA__" type="application/json">` 的 `props.pageProps.currentHeaderCookies`，
并在 `persistGlobalData` 里再复制一份完整 Cookie 头。

结果：被显式标记 `HttpOnly` 的会话签名 Cookie `.EA.Private` 以**明文**出现在响应正文里。
"JS 读不到 `document.cookie`" 这唯一防线被服务端自己作废——**读到正文就等于拿到可直接投递的完整会话**，
无需任何 JS 读 cookie 的技巧。

## 2. 前置条件

- 一个自控账号（本族可走 `/api/Site/SignupV2/1` + `captchaType:0` 数字图形码自助注册，注册响应直接下发
  `.EA.Public` / `.EA.Private`）。
- 一条能到达应用层且**不改写响应**的出口：本族按出口地域可能 301 到 `*.uk` 备用域（属伪影，
  换允许地区出口或走 Tor `socks5h://127.0.0.1:9050`，requests `trust_env=False` + 显式 proxies）。
- 串行 ≥2.5s/请求，每发带唯一 `?cb=<rand>` 便于排除缓存。

## 3. 复现四步

### 3.1 建立基线会话（保存 Set-Cookie 原值）

```
POST https://<host>/api/Site/SignupV2/1?cb=<rand>
Content-Type: application/json
x-site-id: 101

{"userpwd":"<base64>","userName":"qaXXXXXXX","email":"<一次性邮箱>",
 "areaCode":"+66","phoneNo":"93846xxxxx","currencyId":2,"langId":1,
 "captchaType":0,"reCaptchaToken":"<图形码 4 位数字>"}
```

期望：`200` + `errorCode: 0` +
`Set-Cookie: .EA.Public=<JWT，非 HttpOnly>; .EA.Private=<86 字符，httponly>; domain=.<主域>`。
把 `.EA.Private` 原值单独存一份，作为后面逐字节比对的基准。

### 3.2 拉取带身份的 SSR 页面

```
GET https://<host>/th/profile?cb=<rand>
Cookie: .EA.Public=<...>; .EA.Private=<...>
Accept: text/html
```

期望：`200` / 约 700KB / `content-type: text/html; charset=utf-8` /
`cache-control: private, no-cache, no-store` / `x-bdcdn-cache-status: TCP_MISS,TCP_MISS`。

### 3.3 从正文还原凭据

```python
import re, json
html = open('profile_authed.html', encoding='utf-8').read()
m = re.search(r'<script id="__NEXT_DATA__"[^>]*>(.*?)</script>', html, re.S)
raw = json.loads(m.group(1))['props']['pageProps']['currentHeaderCookies']   # 一整条 Cookie 头
cookies = {kv.strip().split('=', 1)[0]: kv.strip().split('=', 1)[1]
           for kv in raw.split(';') if '=' in kv}
print(len(raw), len(cookies.get('.EA.Public', '')), len(cookies.get('.EA.Private', '')))
```

判据：`currentHeaderCookies` 长度数百字节，切出的 `.EA.Private` 与 3.1 的 Set-Cookie 值**逐字节全等**
（同值在正文中出现 **2** 次：`currentHeaderCookies` + `persistGlobalData`）。

同一内联点在其它渲染路由同样命中：

- `GET /_next/data/<buildId>/th/profile.json`（application/json，约 663KB）
- `GET /th/vip`（约 697KB）与 `GET /_next/data/<buildId>/th/vip.json`（约 663KB）

`<buildId>` 从任意页面 `__NEXT_DATA__.buildId` 取；四条路由的 `.EA.Private` 值与会话完全一致。

### 3.4 决定性验证：全新 TCP 会话，只用正文还原的两枚值

```
POST https://<host>/api/AccountStrict/GetCustProfile?cb=<rand>
Content-Type: application/json
x-site-id: 101
Cookie: .EA.Public=<正文还原值>; .EA.Private=<正文还原值>

{}
```

期望：`200` + `errorCode: 0` + 该账号档案（userName / custId / 掩码手机号）。
再补两发确认权限完整：`/api/Account/GetBalance`、`/api/Payment/GetStatement` 均 `200 / errorCode 0`。

> 这一步是定性的关键：不携带任何其它状态、不依赖浏览器、不经 `document.cookie`，
> 仅用响应正文里的字符串即通过认证 ⇒ HttpOnly 防护被完全抵消。

## 4. 阴性对照（必做，否则无法排除缓存型全局泄露）

- 匿名 `GET /th/profile` → `307` 跳 `/login`。
- 匿名 `GET /_next/data/<buildId>/th/profile.json` → `200/102B`
  `{"pageProps":{"__N_REDIRECT":"/login?redirectTo=%2Fprofile","__N_REDIRECT_STATUS":307}}`，**零 .EA 内联**。
- 带会话响应 `cache-control: private, no-cache, no-store, max-age=0, must-revalidate` +
  `x-bdcdn-cache-status: TCP_MISS,TCP_MISS`、无 `age` ⇒ 边缘未把带凭据正文共享给匿名方。
- 该族 `/th/profile` 与 `/_next/data/*.json` 的 CORS 实测全阴性（`access-control-allow-origin` /
  `allow-credentials` / `allow-methods` / `allow-headers` 全部缺失，三档 Origin 对响应体零影响，
  OPTIONS 预检被当普通 GET 处理），**阳性对照**同会话 `POST /api/AccountStrict/GetCustProfile` 却能拿到
  `access-control-allow-origin: *`（证明信道能看见 CORS 头）。
  ⇒ 不能跨源直接读正文；当前触发面限于「能读到本域响应正文的位置」：站内任一同源页面的 JS
  （任一 XSS/HTML 注入即可升级）、日志/代理/截图/归档留存环节。

## 5. 危害与定级依据

1. **敏感对象是会话签名密钥本身**（不是 `.EA.Public` 那种可公开的 JWT），且正文里就是明文，
   不依赖任何解析技巧。
2. 该族会话**不可吊销**（改密/登出后旧 `.EA` 仍有效），且持会话可**免旧口令改密**
   ⇒ 正文一旦被留存，得到的是一次性永久接管，受害者改密也无法止损。
3. 定 **high** 而非 critical 的唯一原因：尚未取得「从验证者可控页面读回正文」的同源读原语。
   一旦在该域拿到任一正文回显 / HTML 注入 / 同源可执行点，立即升 **critical**
   （读 `/th/profile` 正文 → 复刻会话 → 免旧口令改密 → 不可吊销接管）。
4. 定 high 而非 medium：不受影响面只有四条模板，而是整个 SSR 层都在同一内联点泄露。

## 6. 失败时的常见原因

| 现象 | 原因 / 处理 |
|---|---|
| `/th/profile` 200 但正文无 `currentHeaderCookies` | 打到的路由不需身份，或该版本已修；换 `/th/vip`、首页同法复验 |
| 301 跳到 `*.uk` 备用域 | 出口地域不对（本族按出口 IP 分流域名）；换允许地区出口或改走 Tor |
| 全部请求 000 / TLS EOF / 响应体被改写 | 走了 mitm 录制代理；改直连（`--noproxy '*'` / `trust_env=False`） |
| 有 `currentHeaderCookies` 但只有 `.EA.Public` | 该请求本身没带 Cookie（不是持会话渲染）；先确认 3.2 的发包 |
| 3.4 返回 401 / ec114 / 196B 短包 | 凭据被截断（`.EA.Private` 含 `_`/`-`，注意 shell 转义与 URL 编码） |
| 匿名请求也看到内联 | 极高危（缓存型全局泄露）：核对 `x-bdcdn-cache-status` 是否 HIT、`age>0` |

## 7. 检索词

Next.js、__NEXT_DATA__、currentHeaderCookies、persistGlobalData、SSR 内联、Cookie 头、
HttpOnly 失效、.EA.Private、.EA.Public、会话复刻、MemberSite、session in response body、
credential in HTML、info-expose