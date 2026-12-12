# Nuxt3 静态站内联 `window.__NUXT__.config` 泄露构建机绝对路径与项目结构

## 前置条件
- 目标为 Nuxt 静态托管产物（Nuxt 3 `nuxi generate`，老版本 Nuxt 2 `nuxt generate` 同理）。
- 指纹：响应头 `server: AmazonS3` / `x-cache: Miss from cloudfront`；HTML 含 `window.__NUXT__={}`、`/_nuxt/<hash>.js`；存在 `/200.html`（Nuxt 3 的 SPA fallback 壳）。
- 零账号 / 零 Cookie / 零 Token，公网直接可达。

## 原理
Nuxt 构建时把 `runtimeConfig.public`（含 `@nuxtjs/i18n` 的 `configLocales[].files`）序列化进每个 HTML 的内联脚本。
`files` 直接取自**构建机上的语言文件绝对路径**，未做相对化/脱敏，于是：

- 构建机盘符与工作目录（Windows `D:/project/<内部项目名>`）
- 内部项目名 / 语言文件布局
- `buildId`、`buildAssetsDir`、`cdnURL` 等构建参数

被原样写进静态产物，任何匿名访问者都可读。

## 复现（实测命令与回显）
```bash
# 基线：首页
curl -sk --noproxy '*' "https://<TARGET>/" -o root.html -D root.hdr
# 期望：HTTP/2 200，server: AmazonS3，x-cache: Miss from cloudfront，content-length ~1e5

grep -o 'D:/project/[^"]*' root.html | sort -u
# 本实例输出：
#   D:/project/<内部项目名>/locales/zh-cn.json
#   D:/project/<内部项目名>/locales/en-us.json

# 交叉确认：Nuxt3 SPA 回退壳页同样携带
curl -sk --noproxy '*' "https://<TARGET>/200.html" -o 200.html -D 200.hdr
# 本实例：HTTP/2 200，content-length 1539，last-modified Fri, 10 Jan 2025 05:56:15 GMT
grep -o 'D:/project/[^"]*' 200.html | sort -u     # 同一串复现
```

内联原文形态（截断，仅结构参考）：
```js
window.__NUXT__={};
window.__NUXT__.config={public:{i18n:{... configLocales:[
  {code:"zh-cn", language:"zh-CN", files:["D:/project/<内部项目名>/locales/zh-cn.json"]},
  {code:"en",    language:"en-US", files:["D:/project/<内部项目名>/locales/en-us.json"]}
], ...},
app:{baseURL:"/", buildId:"<uuid>", buildAssetsDir:"/_nuxt/", cdnURL:""}}}
```

## 判据
1. HTTP 200 且 HTML 含 `window.__NUXT__`（确认 Nuxt）。
2. 正则命中**构建机绝对路径**（Windows `X:/...`、Unix `/home/<user>/...`、`/var/www/...`）——只有 `/_nuxt/` 相对路径不算。
3. `/200.html`（或任一切片/回退壳）同样携带 ⇒ 属构建时批量写入的产物属性，不是单页渲染差异。
4. 可选伴随观测：静态对象普遍返回 `access-control-allow-origin: *` + `vary: Origin`。因内容本身公开，**单独不构成高危**，只作记录。

## 影响边界
- 泄露：构建机盘符/工作目录、内部项目名、语言文件布局、buildId。可用于定向社工、推断源码结构、为后续路径猜测（`/src/main.ts`、内部包名）提供素材。
- **不含可直接利用的凭据**：本实例 10 个 chunk 全量 grep，`axios` / `X-Requested-With` / `Authorization` / `localStorage` / `JWT` / `AKIA` / `ghp_` / `sk_live_` 计数均为 0；未发现后端 API 调用、鉴权头、硬编码密钥或管理后台入口。
- 因此定性为 info-expose / low，不要当 RCE 或高危信息泄露上报。

## 失败时的常见原因
| 现象 | 原因 / 处置 |
|---|---|
| 首页无 `window.__NUXT__` | 非 Nuxt：Next.js 找 `__NEXT_DATA__`、SvelteKit 看 `x-sveltekit-page` 头、纯 Vite SPA 无内联配置 |
| 只命中 `/_nuxt/` 相对路径 | 构建时已相对化/脱敏，或 i18n 未用 `files` 绝对路径 → 不构成本条 |
| 403 / 挑战页 / 空体 / 响应被改写 | 必须 `curl --noproxy '*'` 直连；S3/CloudFront 对代理出口常返回改写页（最大假阴性来源） |
| 只测首页就下结论 | 补 `/200.html` 交叉；只单页命中要怀疑是边缘定制页 |
| 认为 ACAO:* 是主漏洞 | 静态公开内容放开跨域影响极低，主漏洞是绝对路径泄露 |