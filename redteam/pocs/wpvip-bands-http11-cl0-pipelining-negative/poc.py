复用骨架与 /opt/artex/redteam/pocs/wordpress-vip-automattic-edge-desync-clte-tecl-h2-downgrade/poc.py 相同（python3 原生 ssl，直连 443，清 *_proxy）。

变体（canary A=/zz-desync-<rand>，B=/zz-desync-<rand>b，全部唯一随机）：
1) 正控：GET A + GET B 顺序写同一连接 → 期望 2 条响应
2) CL.0：POST A + "Content-Length: 0" + 紧跟 GET B
3) CL.0 打敏感路径：POST / + CL:0 + 紧跟 GET /.env
4) CL.TE：CL=<len> + TE: chunked，body="0\r\n\r\n"+GET B
5) TE.CL：CL: 4 + TE: chunked，body 内嵌伪 chunk
6) TE 混淆：xchunked / TE: chunked + TE: identity + CL

bands.com 实测（2026-11-12，12 连接）：正控 404+404（A/B 各只在自身响应体各 1 次，通道有效）；CL.0 → 404+404（B 仅在第二响应）与 200+403(548B)（/.env 未被绕过），www 上 404+403(548B) 同样未绕过；CL.TE / TE.CL / TE 双头 → 400 + Content-Length: 552 + Connection: close；xchunked → 501 + 560B + close。基线：/.env=403/548B，/wp-json/<任意>=404 JSON(756B，非 406)。
结论：边缘按 Content-Length 严格串行切分，前后端请求边界无可观测不一致，HTTP/1.1 失步轴（含 CL.0）关闭。