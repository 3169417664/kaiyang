# 结论
luxiprize.net 边缘链（Go net/http 前置 → core-nginx → Nuxt/Nitro，443 与 3020 同一前置）对请求走私/去同步免疫，勿再重打。

# 判据/证据
1) 前置为 Go net/http（原生错误串 "Unsupported transfer encoding" / "400 Bad Request: invalid header name" / "404 page not found"）。
2) CL.TE：POST / + CL:4 + TE:chunked + body "0\r\n\r\n"+<req> 会执行第二请求，但它被**前置自身**重新解析并做 vhost+ACL（smuggled Host:127.0.0.1 → Go 404 page not found；绝对URI → Go 404）。等同 pipelining，非边界绕过。
3) 优先级：TE+CL:100 而 body 仅 5B → 立即响应；CL:100-only(body 5B) → 挂起 0 字节超时。两者共存时前置优先 TE，与后端 nginx 一致 → 无 CL.TE/TE.CL 分歧。
4) TE 变体：'chunked, identity'、'identity, chunked'、xchunked、双 TE 头 → 501；"Transfer-Encoding :"（冒号前空格）→ 400 invalid header name；重复 CL → 400。仅单一 chunked（大小写不敏感/obs-fold/chunk-ext 接受）放行。
5) H2：H2.CL body>CL → RST_STREAM PROTOCOL_ERROR；body<CL → 502 Bad Gateway；H2.TE(chunked)+0-chunk tail 多轮未见 stream 响应投毒。
6) /backup 不是备份代理路由：直连与走私 /backup/pg_db/... 均为 Nuxt 404；/files 由 Cloudflare 承载（Cf-Ray，POST→CF 400），backup 对象匿名 403 仍在外部 DO Spaces。

# 陷阱
418 "I'm a teapot. IP: <客户端出口IP>" 是**概率性反自动化诱饵**（同一请求随机 200/418/无响应且回显客户端公网IP），不能当作 /backup ACL 或"被绕过/被封"的证据；判阴性必须做多轮对照。