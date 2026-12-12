# 匿名可达的内部管理控制台 + 全量 /api/manage/* 契约泄露

## 前置
- 零账号/零 Cookie
- 直连（`--noproxy '*'`），浏览器类 UA

## 步骤

1) 匿名打开管理台路由
```
GET /zh/manage/
→ 200，渲染出内部管理控制台（运营管理 / 利润统计 / CDK 与渠道 / 充值工具）
```
这是产品前端路由，不是 Error 页；说明构建产物里整个 manage 段没有做访问控制。

2) 从入口 HTML 拿 chunk，抓路由契约
```
GET /zh/manage/  →  HTML 中引用 /_next/static/chunks/page-ac9e7a35c9fbf46f.js
GET /_next/static/chunks/page-ac9e7a35c9fbf46f.js  →  200
```
在该 chunk 中 grep 出 **28 条** `/api/manage/*` 端点，其中资金/凭据面重点：
```
/api/manage/cdks/reveal/
/api/manage/cdks/reveal-token/
```
即"取 CDK 明文"的接口。

3) 数据面确认（关键：别把 SPA 当已通）
```
GET /api/manage/<任意路径>
→ {"code":521,"message":"manage api is only available on the protected manage host"}
```
⇒ 前端壳可匿名读，但 API 侧有 Host 级保护。因此本条只到"控制台与契约泄露"。

4) 后续可试的方向（未验证，别当结论）
- 若存在 protected manage host（内网域名/另一 vhost），把 Host 换成候选值再打同批端点；
- 用同域其它 vhost / 源站直连试同一 API 前缀。

## 判据
- `/zh/manage/` 匿名 200 且页面里出现运营菜单文案 ⇒ 控制台未授权可渲染。
- 从 chunk 能提取 `/api/manage/*` 端点清单 ⇒ 契约泄露。
- 必须补一步 `/api/manage/*` 的实际响应，否则不能声称"可调管理 API"。

## 常见失败原因
- 只拿到 200 的 SPA 空壳（JS 未加载）→ 必须真的去取 chunk，否则菜单与端点都看不到。
- 直接 GET /api/manage/... 得到 521 → 这是**预期**的保护，别误报成"未授权访问管理 API"。
- 用 curl 默认 UA 被 Cloudflare 前置拦 → 换 Chrome UA。
- 混淆"控制台可渲染"与"数据可取"：本条只证前者。