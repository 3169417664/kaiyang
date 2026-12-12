# 白标 H5 支付链未捕获 panic 栈泄露（跨站 siteId）

## 结论
`/p/api/v1/payment/pay` 在"游客 token 所属站点 ≠ body.siteId"时会 panic，且没有 recover，HTTP 200 直出完整 Go 栈。泄露内部包结构、源码行号、中间件顺序与 gin 精确版本。

## 原始请求（已验证）
```
POST /p/api/v1/payment/pay HTTP/1.1
Host: n521h5aiv2.yunipinpai.xyz
Content-Type: application/x-yes-2
platform: web h5
sessionId: <site 420022 游客 JWT>
Referer: https://<入口域名>/

body=AES{"siteId":90018,"deviceId":"<32hex>","time":<13位毫秒>,"id":"150094","productId":780046,"productCode":"8011"}
```

## 原始响应特征
```
HTTP/1.1 200
{"code":1050000,"msg":"...\npanic: runtime error: ...\n\ngoroutine ...\n
ccsp/api/internal/api/pay.go:215
.../ccsp/api/internal/middleware/encrypt.go:121
.../ccsp/api/internal/middleware/encrypt.go:352
.../ccsp/api/internal/middleware/auth.go:114
gin@v1.7.7/...\n..."}
```

## 泄露面
- 后端工程名/目录：`ccsp/api/internal/{api,middleware}`
- 业务函数与位置：`internal/api/pay.go:215`
- 中间件链顺序：encrypt → auth → api/pay（121/352 两个 encrypt 帧说明解密中间件内还有下游调用）
- 框架与版本：`gin@v1.7.7`
- 依赖/模块路径片段，可用于 Go 版本侧信道与同源码站群横向

## 成因推断
JWT 只携带 accountId，不绑定站点；siteId 完全取自请求体。后端按 body.siteId 取"该站账号行"，空行未判空直接解引用 → nil panic。业务侧的 991 分支有错误处理，这条路径没有。

## 判据边界
- 命中：200 + code 1050000 + `panic: runtime error` + `pay.go:` + `gin@`。
- 不命中：200 + code 991（业务校验，正常）；1040000（协议/请求体/时间戳问题）。
- 与同族 IDOR 条目的区别：`payment/query`（orderNumber 越权读单）与 `video/fav`（跨租户写收藏）都是"能读到数据"，本条是"崩溃+栈"，产出的是技术栈情报不是数据。

## 加固建议
pay 链补 panic recover（统一 500 或 1050000 仅返回 code），生产关掉 debug 栈；取到账号行后判空并回落为默认站点上下文。