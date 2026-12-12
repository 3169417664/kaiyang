# 结论
https://mail.9g.com/login/localproxy/imgcheckcode/get_img 的 identity 参数不是上游主机，SSRF 假设证否。

# 基线（真实流程）
1) POST https://mail.9g.com/rpc/v2/authentication/captcha  Content-Type: application/json  body={"scenario":"authPassword"}
   → 200 {"captchaKey":"new-<uuid>","captchaURL":"/login/localproxy/imgcheckcode/get_img?type=150_40&identity=mailsso.mxhichina.com&sessionid=new-<uuid>"}
2) GET 该 captchaURL（同一 sessionid）→ 200，150x40 JFIF JPEG，无 Content-Type 响应头

# 变体（同一有效 sessionid，逐次只改 identity，每变体一次）
identity=127.0.0.1                    → 200 1749B JPEG 0.63s
identity=127.0.0.1:80                 → 200 1746B JPEG 0.24s
identity=127.0.0.1:443                → 200 1693B JPEG 0.31s
identity=100.100.100.200              → 200 1729B JPEG 0.26s
identity=100.100.100.200:80           → 200 1615B JPEG 0.28s
identity=mail.9g.com                  → 200 1561B JPEG 0.25s
identity=localhost                    → 200 1715B JPEG 0.26s
identity=nonexistent-abc987.invalid   → 200 1553B JPEG 0.26s
identity=127.0.0.1:8080               → 200 1788B JPEG 0.25s
identity=http://127.0.0.1/            → 200 1759B JPEG 0.25s
identity=127.0.0.1@mailsso.mxhichina.com → 200 1787B JPEG 0.26s
省略 identity（type+sessionid）        → 200 1780B JPEG
省略 type（identity+sessionid）        → 200 1823B JPEG
仅 sessionid                          → 200 1769B JPEG
sessionid 缺失 / sessionid=invalid-abc-123 → 200 0B（空白）

# 结论依据
- 所有 identity 变体返回同形态验证码图，耗时一致，无上游错误、无内网/元数据内容回显
- identity 可完全省略仍出图 → 不参与任何出站取数
- 唯一决定因素是匿名 RPC 签发的 sessionid 票据（可重复使用，每次生成新随机图）
- 登录页内联 JS 仅对服务端下发 checkcodeUrl 追加 &t=时间戳；webmail 0.2.8 的 8 个真实 bundle 中 grep localproxy|imgcheckcode 零命中，无其它同族路径

# 附注
- 响应不带 Content-Type，无效票据返回 200 空体（异常但非漏洞）
- captcha 票据由匿名 RPC 签发且可重放，可作为验证码环节的前置能力复用