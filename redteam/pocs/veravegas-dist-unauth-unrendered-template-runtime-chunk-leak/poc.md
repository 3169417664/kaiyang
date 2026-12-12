# /dist/ 前端构建目录未授权暴露 → 未渲染服务端模板 + runtime chunk 全量枚举 + API 契约还原

## 原理与适用面
Angular（webpack runtime）SPA 的构建产物被直接部署在站点根的 `/dist/` 静态目录，且目录里混入了**服务端模板入口 html**：模板占位符 `{#theme#}` `{#language#}` `{#_config#}` `{#_cache#}` `{#uid#}` `{#whowset(...)#}` 未被后端渲染替换就原样下发。`/dist/runtime.<hash>.js` 内含完整「chunk 名→hash」映射，全部 chunk 匿名可下载，因此无需注册/登录即可还原整个前端业务源码与 API 契约（含资金接口路径、请求体字段、api 基址、内部开发主机名残留）。适用于一切「站点根构建目录可匿名访问 + runtime 暴露 chunk 表」的 SPA 站点。

## 前置条件
- 全程匿名，不带任何 Cookie / Authorization；
- 前置 WAF（本例华为云 WAF/ELB）不拦 `/dist/` 下静态资源；
- source map 一般受保护：本例 `/dist/main.*.js.map → 403`，别在 sourcemap 上浪费时间，直接走 runtime chunk 表。

## 复现步骤与判据
1. **未渲染模板判据**：`GET https://www.veravegas.com/dist/`（或 `/dist/index.html`）→ HTTP/2 200、11622B、text/html，body 含
   `<html theme="{#theme#}" lang="{#language#}" ...> window.globalConfig = JSON.parse({#_config#}); window.globalCache = JSON.parse({#_cache#});`
   —— 占位符原样出现即「服务端模板混入构建目录」成立。
2. **构建清单**：`GET /dist/runtime.43d98d360771d60d.js` → 200 application/javascript 16979B，含
   `s.u=e=>e+"."+{"src_app_sentry_sentry-replay_lazy_ts":"a6222b76316f8c50","lazy-withdraw":"bcc049119e1058bf",...}`
   （共 244 个 chunk 名→hash 映射）。
3. **匿名下载主包**：`GET /dist/main.8ddbae2902f411b2.js` → 200 application/javascript 10291871B（10MB），正则 `apiUrl\}/...` 可提取 258 个端点定义（路径 + 请求体字段 + 调用顺序）。
4. **按需模块验证**：`GET /dist/lazy-withdraw.bcc049119e1058bf.js` → 200 33334B，含 `/withdrawal`、`Submit Withdrawal Request`、`withdrawal@whow.net`、表单字段 email/purchaseDate/notes。
5. **阴性对照**：`GET /dist/main.8ddbae2902f411b2.js.map` → 403（sourcemap 受保护，属正常加固，不影响主链路）。

## 可还原的情报面（本例实测）
- api 基址常量：`f={production:!0,apiUrl:`${window.location.origin}/api`}`
- 出款入口定义：`this.httpClient.post(`${y.c.apiUrl}/my-jackpot/payout/prepare`,{email:I,telephone:U})`
- 懒加载 withdraw 模块：`/withdrawal` 路由 + 表单 email/purchaseDate/notes —— 注意这是德国法 §356 撤回权/退款申请表单，**不是提现接口**
- 内部开发主机名残留（开发硬编码，非线上结算主机）：`http://api.suite.v2/curl/?call=OfferAi::...&userId=...`、`http://sharedstorage.v2`
- 前端上报 token（Sentry replay / Braze SDK）

## 边界与证否（同一轮核查确认，别再走）
- 前端 bundle 内 `merchant` / `hmac` / `secret` / `privateKey` / `apiKey` / `iban` 全部 0 命中；`signature` 仅属 Braze SDK → **前端源码不含商户凭据**，凭据路线在前端拿不到。
- 唯一出款状态机 `/api/my-jackpot/payout/prepare` 实测返回 `405 Jackpot is not elligible for money payout. [prepare]` → 平台侧已关闭该出款路径。
- 入金为第三方托管收银台 `payment.whow.net`，商户号/签名参数只存在于服务端跳转链接中，不在前端 bundle。

## 失败常见原因
- `/dist/` 返回 403/404：构建目录不在站点根，改从首页 `index.html` 的 `<script src>` 反推真实静态目录（/static/、/assets/ 等）；
- chunk 404：站点发版后 hash 变化，先重新拉最新 `runtime.*.js` 再枚举；
- WAF 拦截：带常规浏览器 UA、HTTP/2 直连重试（本例 WAF 不拦静态资源）。

## 修复建议
- `/dist/` 下仅暴露最终静态资源（带 hash 的 js/css/图片），不要把服务端模板文件、未渲染入口 html 放进静态目录；模板注入应由后端渲染后再返回，构建产物与模板目录分离部署；
- 对 `/dist/` 增加白名单式访问控制（仅允许已存在的静态资源扩展名/路径），目录列表与 source map 统一 404；
- 移除前端 bundle 中的内部开发主机名（`api.suite.v2`、`sharedstorage.v2`）与调试代码路径（如 `curl/?call=OfferAi::...`）。