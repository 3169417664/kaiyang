# 判据：路径级规则 vs 默认拒绝

1) 先打基准 `/`（以及 /robots.txt）：
   - `/` 200 或非 403，只有目标路径 403 → 路径级规则，百分号编码有效（见 code=cloudfront-path-403-percent-encoding-bypass）。
   - `/` 与 /robots.txt 都是同一张 403 小页面 → 默认拒绝，本节结论：别在编码上耗预算。

2) 区分「边缘生成 403」与「源站回 403」：
   - 源站回 403 会被 CloudFront **原样透传**（例：Apache 的
     `<h1>403 Forbidden</h1><p>You don't have permission to access this resource.</p>`，79B），
     说明分发能正常回源，只是源站 deny（多半是 `Require all denied` 或 IP allowlist）。
   - 边缘生成的 WAF 页是 CloudFront 自己的 919B 模板（`403 ERROR` / `Request blocked.`），
     源站根本没被访问。

3) 判分发允许的 HTTP 方法（很有用，一条请求）：
   `curl -X OPTIONS https://HOST/`
   - 回 `403` + 1053B 正文 `This distribution is not configured to allow the HTTP request method
     that was used for this request. The distribution supports only cachable requests.`
     ⇒ 该分发的 Allowed HTTP Methods 只配了 GET/HEAD，通常是静态/内容分发，不是 API 后端。
   - 回源站自己的 403/405 ⇒ 方法放行到源站了。

# 阴性对照证据（task#24 xstaging.tv，2026-11-05）

三台 WAF 403:919（security / beta0 / wat，各 4 个边缘 IP）：
30 条/台变体全 403:919；把 `Request ID: ...` 屏蔽后正文 SHA256 归一化值三台均为
`A49038B13DB6E9A0`（== 基准逐字节同形）。变体含：
`/%68ealth /h%65alth /he%61lth /%61pi/v1 /api/%76%31 /%61pi/%76%31 /%61ccounts /%6cogin
/health%2F /api%2Fv1 /%2Fhealth //health /health// /./health /health/. /../../health
/Health /HEALTH /health;jsessionid=1 /health?x=1 /health%20 /%2e/health /health%00
/%68%65%61%6c%74%68` 与基线 `/ /health /api/v1 /api /accounts /login`。
唯一非 919 的是 `/health%00` → 400:915（畸形请求，不是放行）。

testcde（分发 d2dq5z80e2uosm.cloudfront.net → 13.225.158.23/.60）：30 变体 + 8 条静态路径
（/robots.txt /favicon.ico /.well-known/security.txt /index.html /assets/ /static/js/main.js
/healthz /cde/）全 403:79，正文固定 Apache 403 文案，归一化 SHA 全为 `3C0492EF7D67DAB1`。
即源站可达但全路径 deny。

# 顺手排除的变量
- HEAD：403 + 0 字节（正常，不是绕过）。
- `X-Forwarded-For: 127.0.0.1`、`X-Forwarded-For + X-Forwarded-Host: localhost`：无变化。
- 去掉 UA：仍 403:919（不是 UA 型规则）。
- 换边缘 IP（同主机 4 个 A 记录）：逐字节一致（不是单 POP 故障）。
- 改 Host 到同分发的备选域名：testcde 上 Host=cde.xstaging.tv → **421:1003 Misdirected Request**
  （= 该名字不是此分发的 Alternate Domain Name）；Host=分发默认域 → 仍 403:79（源站仍拒）。

# 结论与转向
默认拒绝型 WAF 上，编码/大小写/双斜杠/点段/query/分号这些"改路径语义"的手法全部无效，
不要据此写"目标不可达"或"面不存在"。转向点应是：换分发（找该主机别的 CDN/直连 origin）、
换出口（不同国家出口验证是否地域规则）、或换到"源站可达但路径受限"的那类主机上做路径爆破/别名 vhost。