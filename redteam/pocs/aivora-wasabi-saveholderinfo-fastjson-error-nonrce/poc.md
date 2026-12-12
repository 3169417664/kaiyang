目标：Aivora（ws.aivora.com，Host ws + X-Forwarded-Host api.aivora.com，需任意 exchange-token）POST /funding/api/wasabi/v2/saveHolderInfo。

现象：idFrontId/idBackId/idHoldId 投 `1'/**/||/**/'1'='1`（前置 140KB pad 过华为云 CW）→ 200/1814B，msg 回显 fastjson-2.0.61 `illegal fieldName ... <html>...403 Forbidden...window.__CF$cv$params...`，即把下游 CF 403 整页回显。

利用面判型（24 发实测，全阴性）：
1) *Id 不控下游 URL：绝对 URL / `//host` / `///host` / `@host` / 查询串注入全部回基线 200/110B/sha1 192f2295c9c03463；webhook.site canary total=0。
2) *Url 不被服务端 fetch：idFrontUrl/idBackIdUrl/idHoldIdUrl 指向 webhook、不可达 10.255.255.1:81、内网 172.17.199.191:8080 → 全部 110B 同锚、无 ≥2.5s 时延、webhook 零回连（早期「*Url 只非空校验」结论在完整通过体下仍成立）。
3) 无命令注入/路径穿越：`;sleep 3`、`$(sleep 3)`、反引号、`\n`、`%zz`、`../../../actuator/env`、`..%2f..%2f` 全 110B 同锚。
4) `||` 不是本地运算符：`a||b`、`a|b` 均 110B；触发 1814B 的是「引号+注释+|| 的 SQLi 签名」被下游 CF WAF 命中 ⇒ 值是下游请求的业务字段，URL 不可控。
5) 请求侧不是 fastjson：unquoted-key 体 → HTTP 400 Spring 标准错误 path=/wasabi/v2/saveHolderInfo（Jackson 严格解析）；`@type` Class/AutoCloseable/JdbcRowSetImpl(ldap/http) 三态与合法体逐字节同锚 → autotype 不生效。fastjson 2.0.61 仅解析下游响应，下游固定不可控 ⇒ autotype gadget 无输入。

判据复用手法：先发 unquoted-key 体区分 Jackson/fastjson（400 vs 正常业务错误），再发 @type 三态；对「异常回显下游响应」的 handler，用 webhook.site canary + 不可达内网地址测 SSRF（比对字节锚与时延），用 `a||b` 与 `1'/**/||/**/'1'='1` 对照区分「本地求值」与「下游 WAF 命中」。
结论：该错误回显是纯 info-leak，无 SSRF/请求注入/命令注入/反序列化 RCE；110B 业务锚 vs 1814B fastjson/CF403 可用于判断请求是否到达下游。