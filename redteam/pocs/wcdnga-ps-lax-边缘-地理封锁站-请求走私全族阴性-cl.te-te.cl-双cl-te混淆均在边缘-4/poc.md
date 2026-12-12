# 结论
目标 888.dsyule58.com（CNAME 888.dsyule58.com.wcdnga.com → 174.35.86.232，边缘带 x-req-id:*_PS-LAX-*、X-Client-Country-Code，后端 nginx/PHP 且放行请求带 whoami: Dachiyidun）的前置各层都是权威分帧者：CL+TE 冲突、非法 chunk、重复 CL、未知/多重 TE 一律在边缘 400/501，合法 CL+TE 的尾随字节从不作为第二请求执行。请求走私全族阴性，无法用走私把被 WAF 关键词规则遮蔽的注入载荷送过后端。

# 实测矩阵（自建 raw socket，HTTP/1.1，:443 用 ALPN http/1.1）
| 变体 | 结果 |
|---|---|
| :80 基线 GET | 302 / 138B / keep-alive |
| :80 两条合法 GET 流水线 | 0 字节，连接被关（前端不回答流水线请求） |
| :80 CL=7 + TE:chunked + 非法 chunk ZZZ | 400 / 2508B / close，x-req-id *PS-LAX*（按 TE 解析并拒绝） |
| :80 CL=5 + TE:chunked + "0\r\n\r\n" + 尾随 GET | 仅 1×302 + close，尾随未执行 |
| :80 CL=6 + TE:chunked（TE.CL）+ 尾随 GET | 仅 1×302 + close，尾随未执行 |
| :80 双 CL 5 / 6 | 400 / 2509B（x-ws-request-id 外层） |
| :80 TE: xchunked | 501 / 560B |
| :80 TE: "chunked, identity" | 501 / 560B |
| :80 TE: "chunked "（尾空格） | 400 / 2508B（按 chunked 解析后拒绝） |
| :443 CL+TE 非法 chunk | 400 / 2511B（正常为 403/548B 国家封锁，400 先于 403） |
| :443 双 CL 5/6 | 400 / 2511B |

# 环境坑（复用者必读）
- 直连 :443 会被按出口国家硬封（本测试机 US → 403/548B，X-Client-Country-Code: US）；X-Forwarded-For / CF-IPCountry / X-Real-IP 均不能伪造国家码。
- 平台录制代理（如 127.0.0.1:21105）对该目标做 TLS MITM（客户端看到的证书 issuer = mitmproxy CA），它按自身 HTTP 模型重新分帧后转发，**无法用它做原始帧走私测试**；且其上游可能出现 SSLEOFError（unexpected eof while reading），换节点无效。
- 结论须区分：「边缘各层权威并拒绝歧义帧」是 observed；「WAF→PHP 端到端不 desync」在只有 MITM 代理可达时无法实测，只能记 inferred。
- 正交绕过线索：若前置内容规则只扫正文前若干 KB（见 waf-body-scan-depth-prefix-padding 条目），可用超大无害 JSON 字段把关键词推到扫描窗之外；对「两关键词共现」型规则可试 variables/fragment 拆分。