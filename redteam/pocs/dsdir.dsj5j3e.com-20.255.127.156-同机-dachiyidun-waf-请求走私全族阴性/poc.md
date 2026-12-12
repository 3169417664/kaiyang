# 结论
dsdir.dsj5j3e.com（A 20.255.127.156，Dachiyidun WAF 与 nginx/PHP 同机，无 CDN 边缘）不存在请求走私面：单一 nginx 解析器对一切歧义帧在内容判定之前先 400，h2c Upgrade 不被支持也不产生降级。

# 实测矩阵（raw socket，ALPN http/1.1，间隔 15s）
| 变体 | 结果 |
|---|---|
| 正控 GET /APIV2/Base/ | 200，PHP/5.6.40，Whoami: Dachiyidun，chunked 体 "11\r\n非法操作index"（17B） |
| 负控 GET /APIV2/WebRecharge/index/ | 403 nginx 146B 页 |
| CL.TE（CL=len + TE:chunked，body="0\r\n\r\n"+GET /APIV2/WebRecharge/…） | 400 Bad Request（150B） |
| TE.CL（CL:4 + TE:chunked，chunk=走私请求） | 400 |
| 双 Content-Length（5 与 len） | 400 |
| h2c Upgrade（Connection: Upgrade, HTTP2-Settings + HTTP2-Settings: AAMAAABkAAQAAP__ + CL body） | 200，http_count=1，尾随请求不执行，无降级 |
| 正文关键词对照 POST /APIV2/Base/ + 纯CL正文含 "GET /APIV2/WebRecharge/index/ HTTP/1.1" | **200 OK（不拦截）** |

# 复用要点
- 该节点词规则 = URI-only（正文/参数不扫）；888.dsyule58.com（wcdnga 边缘 174.35.86.232）同形态 CL.TE 正文被扫并 403，**两者正文扫描策略不同**，不要把 888 的正文扫描结论外推到 dsdir（反之亦然）。
- 走私不可用，但「URI-only 词规则」意味着：若日后在 dsdir 上找到任何 URI 与后端路由不一致的解析差（路径参数、内部 rewrite、其它 vhost、绝对 URI 形态），可把 WebRecharge / file_content 字面放到正文而非 URI。
- 该节点 443 直连可用；/./ 点段前缀可直达 PHP-FPM（见历史事实）。