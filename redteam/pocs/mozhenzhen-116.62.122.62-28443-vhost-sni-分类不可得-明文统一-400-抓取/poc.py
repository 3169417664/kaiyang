## 结论
mozhenzhen（源站 116.62.122.62）:28443 经同步验真 oracle 做 vhost/SNI 分类 = 不可得。
- 明文 HTTP 到 28443：/, /mzz-admin/, /api/mzz/admin, /admin, /openapi.json, /docs, /login, /v1/models, /health, /%2fmozhenzhen.com%2fmzz-admin —— 不论 Host 是 IP / 116-62-122-62.sslip.io / mozhenzhen.com@userinfo / quanzhua.com，全部同一「400/422 参数」桶，无任何分叉。
- HTTPS 到 28443：https://116-62-122-62.sslip.io:28443/、https://116.62.122.62:28443/、https://mozhenzhen.com:28443/（DNS→CDN）、https://quanzhua.com:28443/ —— 全部「连接失败」桶（3 次复测）。
解释：400 与路径/Host 无关，与 nginx「明文请求打进 TLS 端口」的统一 400 一致；https 失败是因为抓取器 requests 校验证书，而 28443 的证书不匹配任何能解析到该 IP 的名字。

## 关键前置标定（复用时先做）
1. 正控：POST /api/mzz/verification-models 的 endpoint_url = 自建 http://82-148-230-139.sslip.io:8899/x/<b64url(目标URL)>，harness 302 到目标；自建 /v1/models 返模型数组 → 响应 items=[gpt-4o] 即链路通。
2. TLS 校验证明：同服务器分别用「真实 LE 证书主机名」与「IP」访问 https，前者 NOLIST（到达）后者 CONNFAIL ⇒ verify=True。故任何「证书不匹配的 https」都得到 CONNFAIL 假阴性。
3. 偶发假阴性：同一目标一次 CONNFAIL 一次 SUCCESS，阴性结论至少复测 2~3 次。

## 可用侧线（非本结论）
quanzhua.com 的 apex A 记录直接 = 116.62.122.62（非 CDN），证书覆盖 quanzhua.com/*.quanzhua.com，https://quanzhua.com:443 经公网可达 —— 这是无需 --resolve 即可外部直达源站并使用合法 Host 的入口。其 :28443 仍 CONNFAIL。
CT(crt.sh) mozhenzhen 证书 SAN：mozhenzhen.com、*.mozhenzhen.com、esa-check.mozhenzhen.com（后者已 NXDOMAIN）。

## 继续推进的前置
需要 116.62.122.62:28443 真实证书的 SAN，或一个「既解析到该 IP 又被该证书覆盖」的主机名；否则 SNI/vhost 分类无解。