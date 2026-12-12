# XYAdmin/RuoYi /prod-api 未鉴权控制器普查（判据 + 已证否路线）

## 场景
站点为 Vue/Vite SPA + RuoYi 风格 /prod-api，历史上出现过「单控制器漏配鉴权」（如 dspay 收银台、api 扫码会话族）。要判定是否还有其它漏配鉴权的管理/写控制器。

## 做法
1. 零发包从 SPA bundle（js/index.*.js、pay.*.js、qrcode.*.js、chunk 视图）提取全部 `/prod-api/` 契约：method + path + 入参，识别 axios 调用（`.get/.post/.put/.delete`）与 URL 拼接常量。
2. 写面优先，每条 1 发最小无害请求（不存在 id / 空 body / 51B png），判据：
   - 401 `{"code":401,"msg":"请重新登录","data":{"value":"logout"}}` → 控制器已挂鉴权（阴性）；
   - code 200 / 「操作成功」/ 业务错误码 → 漏配鉴权（阳性）。
3. 阴性对照：同站已知需登录的 GET /prod-api/qrcode/getList 应回 401。
4. 必测 .html 后缀变体：RuoYi 出厂 `GET /**/*.html permitAll`。实测（xcy，SB3）**POST/PUT /prod-api/system/config.html 也穿过鉴权过滤器**（不回 401），但落到静态资源处理器 → `{"code":500,"msg":"Request method 'POST' is not supported"}`；SB3 已取消后缀模式匹配，写 handler 无法被 .html 命中。⇒ **不能把「.html 过过滤器」当作写面可用的证据**。

## 实测结论（xcy.jnrc8.com，2026-11-19）
- 管理写面全 401：PUT/POST/DELETE /system/config、POST /system/dict/data、POST /infra/file/upload、POST /orders/test。
- 唯一新增漏配写端点：POST /prod-api/upload/uploadFile（匿名媒体上传，png/jpg/jpeg/webp/heic/heif/mp4/mov/m4v/webm/ogg/avi/mkv 白名单，.jsp/.php 拒；非脚本落地）。
- 已知漏配族：/dspay/{checkOrder,savePayee,uploadVoucher,getAppId,openPage}、/api/{alipay,qq,ysepay}/{init-login,check-qr-status,get-cookies,close-login}（fubei 族 401）、/public/*（设计上公开）、/qrcode/* 写端点需单独测。
- 侧线：POST /public/openBrowserConsole?t=<ms> 返回 HTTP 200 空 body（GET → 405），handler 存在且未鉴权，动作未知。

## 复用提示
- 直连被 CDN 门禁拦为「非法请求」时，改经平台录制代理并带 `Visitorid: <32hex>`、`Timestamp: <ms>`、`Scheme: https:` 三伪头；间隔 ≥12s。
- /system/config、/system/dict/* 的写请求体需 `_sign`（前端用 bundle 内硬编码 RSA 私钥 SHA256withRSA 对 JSON.stringify(body) 签名，见 finding 153）；但鉴权过滤器先于签名校验返回 401，故签名无法绕过会话门。