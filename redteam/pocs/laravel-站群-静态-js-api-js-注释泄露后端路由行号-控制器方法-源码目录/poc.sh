# 站群前端静态 JS 注释泄露后端路由文件行号 + 控制器方法 + 源码目录

## 适用/前置
- 自研 Laravel 系（博彩/资金盘）站群前台，静态资源由开发者直接打包上传，**开发期注释未剥离**。
- 匿名可读，无需 Cookie/Token/登录。
- 本机挂代理易被 fake-ip 劫持，务必 `--noproxy '*'` 直连；带桌面 UA。
- 这条不是"可直接利用漏洞"，是**攻击面测绘弹药**：拿下后台 API 清单/控制器命名/源码目录索引，喂给后续接口枚举、源码库定位、弱口令与越权探测。

## 判据（请求与回显）
1) 裸拉前端封装 JS，按特征 grep：
 ```
 GET /js/api.js HTTP/1.1
 Host: <前台域名>
 User-Agent: Mozilla/5.0
 ```
 命中即算泄露，典型注释形态（行号 + 路由 + 控制器方法）：
 ```
 // 路由取证（admin/routes/api.php）：
 // /member/login L186
 // /member/register L188
 // /member/phone-login L189
 // L225 GET /member/rebate-hall -> MemberController::rebateHall
 // L227 /member/rebate-claim
 // L237-252 /game/api_money | api_moneys | deposit | withdrawal | recovery_last | change_trans
 // 已切除 PaymentController + wallet_payments 表
 ```
 另注意文件末尾/路径中出现的源码目录名（如 `vip4/vip4/wap/js/api.js`）——可作源码库/仓库检索关键词。

2) 批量覆盖：从首页 `<script src>` 抽取全部 JS（bundle 常改名），逐个下载再 grep，避免只看 api.js 漏掉 index-ui.js 等。

3) 命中后的用法（把泄露面转成测绘成果）：
 - 把注释里的路由拼成 `/api` 前缀逐个探（GET/POST + `Accept: application/json`）；未登录返回 401/需 token 即确认"路由真实存在"，为自注册/弱口令/越权路线排序。
 - 控制器方法名（`MemberController::rebateHall`）可用于同站群其它实例的 Webman/Laravel 路由 oracle 猜测。
 - 源码目录名 + 被删模块名（`PaymentController`/`wallet_payments`）可去公开仓库/GitHub 搜同源源码。

## 成立标准
- 静态 JS 200 且注释中出现 `routes/api.php` 行号 / `XxxController::method` / 明确路由清单 / 源码目录名 —— 任一即判泄露成立（信息价值随清单完整度上升）。

## 常见失败原因
- 返回 HTML 或 SPA 外壳：被 fake-ip/代理劫持 → `--noproxy '*'` 或 `--resolve` 钉真实 IP。
- 200 但注释已被剥离（生产构建 minify + 去掉注释）：换其它 JS（旧版残留、chunk、source map `.js.map`）再试；source map 存在时价值等同源码。
- Cloudflare 挑战 403：补桌面 UA、`Accept: text/javascript,*/*`、Referer 为同站页面。
- 只 grep `api.js` 漏字段：务必遍历首页全部 `<script src>`；注释也可能在 `/js/index-ui.js` 这类 UI 文件里。

## 关联
- 同站群其它匿名信息泄露：`/api/system/configs?group=system` 泄露后台独立域名（后台入口定位）；后台域 `/admin/index` 未鉴权回显隐藏 door 登录路径。三者拼成「后台入口 + API 清单 + 源码目录」完整测绘图。
