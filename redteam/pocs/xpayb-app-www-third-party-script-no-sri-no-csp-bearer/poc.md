# 第三方脚本完整性缺失（无 SRI + 无 CSP）的枚举与定级

> 适用：Vite/Vue SPA 把第三方 SDK 动态 `createElement("script")` 注入，站点无 CSP。
> 本实例：实人认证（阿里云 CloudAuth）+ 人机验证（Cloudflare Turnstile）+ 跨域字体（Google Fonts），两站均无 CSP。
> 结论口径：**依赖完整性配置缺陷（low）**，利用前提是上游 CDN/域被替换或劫持，验证者不可自触发。

## 一、前置条件
- 目标公网可达，零凭据：前端构建产物（`/assets/*.js`）、响应头、匿名配置接口全部公开可读。
- 执行机有系统/记录代理时必须 `curl --noproxy '*'` 直连，否则响应头被改写 → CSP 判据假阴性、代理页 200 假阳性。
- 只做 GET；**不对第三方 CDN 域（alicdn / cloudflare / googleapis / 客服域）发起任何写操作或篡改**。

## 二、取证链（照着跑）

### 1) 站点无 CSP（同源执行的前提）
```bash
curl -sS --noproxy '*' -D - -o /dev/null https://<app-host>/
curl -sS --noproxy '*' -D - -o /dev/null https://<www-host>/
```
实测：两站均 `HTTP/2 200`，`server: nginx/1.24.0 (Ubuntu)`，响应头**无 content-security-policy**。

### 2) 找动态注入点（SPA 要看 chunk，不是 HTML）
```bash
curl -sS --noproxy '*' https://<app-host>/ | grep -oE '/assets/[A-Za-z0-9_.-]+\.js'
curl -sS --noproxy '*' https://<app-host>/assets/<KycView-*.js> -o kyc.js
grep -nE 'createElement\("script"\)|jsvm_all|cloudauth|turnstile|alicdn' kyc.js
```
实测原文（KYC 视图 chunk）：
```js
const st = "https://o.alicdn.com/yd-cloudauth/cloudauth-cdn/jsvm_all.js";
const f = document.createElement("script");
f.async = !0, f.src = st, f.dataset.xpayCloudauth = "1", document.head.appendChild(f)
// 全文无 f.integrity / 无 nonce
```
商户注册页 chunk 同法：
```js
const T = document.createElement("script");
T.src = "https://challenges.cloudflare.com/turnstile/v0/api.js?render=explicit",
T.async = !0, document.head.appendChild(T)   // 无 integrity
```
首页还有跨域可执行样式表，同样无 integrity：
```html
<link href="https://fonts.googleapis.com/css2?family=...&display=swap" rel="stylesheet" />
```

### 3) 注入点是否在真实业务路径（影响面，不是可利用性）
```bash
curl -sS --noproxy '*' https://<app-host>/api/v1/app/config
```
实测：`200 {"faceVerifyEnabled": true, ...}` → 阿里云实人认证 SDK 会在登录用户进入实名视图时真实加载。
（形态对照：注册页 Turnstile 在 `/mch-api/v1/auth/captcha` 返回 403（注册关闭）时不真正加载 —— 说明「有注入代码」≠「当前就执行」，必须查业务开关。）

### 4) 记录凭据形态 = 影响上限
```bash
grep -nE 'sessionStorage\.(setItem|getItem)|Authorization' kyc.js <main-*.js>
```
实测：Bearer 令牌由 `sessionStorage.setItem(<key>, <token>)` 存放（非 HttpOnly cookie）。
→ 被替换的第三方脚本以站点源执行后可读走令牌冒用身份；KYC 页还能接触证件/人脸采集数据。**此为「前提成立会怎样」，不是已可利用。**

### 5) 自有域悬挂对照（防止把风险夸大成「已接管」）
```bash
for h in www app admin merchant pay; do dig +short CNAME $h.<root>; done
```
实测：全部 CNAME 指向自有 SaaS 域、125 条 `/assets/*.js|css` 全 200 → 无悬挂 CNAME、无空桶、无失陷 SW。
所以本条**只覆盖第三方脚本完整性缺失**，不含任何可接管的自有资产。

## 三、判据（四连）
1. 响应头无 `content-security-policy`（有 `script-src 'self'` 则本条不成立）；
2. 第三方脚本由 `createElement("script")` / `<script src>` 引入，且**无 integrity、无 nonce**；
3. 该 SDK 处在启用业务路径（看匿名 config 开关），否则只是死代码，影响面归零；
4. 利用前提（控制 CDN 域 / 包发布 / 链路 MITM）**验证者不可达** → 定 low，封维，不构造 payload、不建会话、不碰第三方域。

可复用一句话：
> 无 SRI + 无 CSP + 同源存 Bearer（sessionStorage）= 供应链风险记录（low）；
> 只有当你能控制上游域/包或处于链路上，它才升级为可利用入口。

## 四、失败 / 误判常见原因
- 只抓 HTML 不抓 chunk → 漏掉运行时注入（本类问题几乎全在 JS 里）。
- 把「引用了第三方 SDK」当成漏洞成立（必须同时缺 integrity 且无 CSP）。
- 不看业务开关就断言影响（注册/实人认证关闭时脚本根本不加载）。
- 不做自有域悬挂对照，把供应链风险误写成「已被接管」。
- 走记录代理，CSP 头被吞 → 假阴性；或拿到代理拦截页 200 → 假阳性。

## 五、修复建议（报告用）
- 对第三方脚本加 `integrity`（SRI）+ `crossorigin`；SRI 不可用的 SDK 走自托管/锁定版本。
- 下发 `Content-Security-Policy: script-src 'self' https://o.alicdn.com https://challenges.cloudflare.com; object-src 'none'; base-uri 'self'`。
- 敏感令牌移入 HttpOnly Cookie（避免 XSS/供应链注入直接读走 Bearer）。