【结论】preview-proxy.s5.udesk.cn 的 WOPI /contents 不做任意 HTTP 抓取，只把目标 URL 交给 Aliyun OSS SDK 取对象。
非 OSS 主机一律返回 500 com.aliyun.oss.OSSException: No body in response, http status code 403（[ErrorCode]: Unknown [RequestId]: …）。
=> 在该部署上，server-side request validation / 任意 URL 抓取 / 内网探测 全部【不成立】，不要继续投入。

【前置】零凭据；必须直连（requests trust_env=False / curl --noproxy '*'），fid 与 token 构造见
kb 条目 udesk-s5-preview-proxy-wopi-token-forge-private-oss-object-r。

【实测矩阵（2026-11-18，task#15 / finding_id=325，执行机直连）】
目标 URL                                      结果
https://example.com/robots.txt                500 RuntimeException: com.aliyun.oss.OSSException No body in response, http status code 403
https://example.com/dummy.pdf                 500 同上
https://<target-site>/robots.txt              500 同上
http://<target-site>/robots.pdf               500 同上
https://www.udesk.cn/robots.txt                500 同上
不存在的对象 / 不存在的 bucket                400 text/plain「预览文件不存在」
跨账号桶（平台凭据无权限）                     500 OSSException 403

【判读要点】
- 500 OSSException 的出现说明服务端确实走到了 OSS SDK，但**没有**发起对外 HTTP GET；这不是 SSRF，也不是 WAF 拦截。
- 400「预览文件不存在」才是 OSS 层 404（对象不存在），可作 key 正确性校验，但不能当端口 oracle。
- 若某次在 s5 上真拿到外部内容（200 + 目标 body），才可能是新部署/新版本行为，需重新取证；不要凭 s9 的经验外推。
- 同族对比：s9/s11/s12（*.udeskglobal.com）的同名接口确实可任意 URL 抓取并回显（见
  udesk-preview-proxy-wopi-zerocred-arbitrary-url-fetch-echo）；s5 中国域不成立，两者判据不能混用。

【仍然成立的部分】该接口的零鉴权 + token 可离线伪造本身成立，可利用点是读取本平台 OSS 桶（如 s5-cs-pub-std）中的 private ACL 对象并原样回显，见正条目。