# Layer7 API Gateway REST 管理接口公网暴露（/restman/）

## 结论
公网 API 网关（边缘 CDN → 后端 Layer7/CA API Gateway）把网关**自身**的 REST 管理接口
`/restman/` 暴露到互联网。匿名 GET 虽被 401 挡住，但响应头把三样东西直接交出来：

- `www-authenticate: Basic realm="L7SSGBasicRealm"` —— 产品与管理认证方式指纹
- `l7-policy-url: https://<HOST>:8443/ssg/policy/disco?serviceoid=<OID>` —— **内部管理端口 :8443** + **策略服务 OID**
- `server: API Gateway`

并且 `/restman/1.0/{services,policies,folders,users,keys,trustedcerts,...}` 整棵管理 API 树
均被映射且返回 401（不是 404），说明管理面整体可达。

配套的 `/ssg/policy/disco?serviceoid=<OID>` 还是一个**匿名 serviceoid 存在性 oracle**：
OID 存在 → 401；OID 不存在 → 500 `Error: Service not found (<oid>)`。

同一网关还映射了业务 API（例如带 API-Key 门禁的业务前缀，未带 key 时返回业务层 400），
说明管理面与业务面同宿主 —— 管理面本不应对外开放。

> 本条只到"管理面暴露 + 内部信息泄露"，**不是认证绕过**：全程未投递任何凭据。

## 前置条件
- 目标公网可达（DNS 常为 CNAME 到 CDN 边缘；可 `--resolve` 直连边缘 IP）。
- 零凭据、零 Cookie。
- 本机挂代理 / Clash fake-ip 时必须 `curl --noproxy '*'`，否则代理页会造成假 200/假连接错误。

## 复现

### 1) 一击判型（看响应头）
```bash
curl -sk --noproxy '*' -D- -o body.txt https://<HOST>/restman/
```
```http
HTTP/2 401
www-authenticate: Basic realm="L7SSGBasicRealm"
l7-policy-url: https://<HOST>:8443/ssg/policy/disco?serviceoid=<OID>
server: API Gateway
content-length: 23

Authentication Required
```

### 2) 确认整棵管理 API 树可达
```bash
for p in /restman/1.0/services /restman/1.0/policies /restman/1.0/folders \
         /restman/1.0/users /restman/1.0/keys /restman/1.0/trustedcerts; do
  curl -sk --noproxy '*' -o /dev/null -w "$p %{http_code}\n" "https://<HOST>$p"
done
```
判据：全部 401 且带同样的 L7 头（不是 404）。

### 3) serviceoid 存在性 oracle
```bash
# 存在的 OID（从 l7-policy-url 头里取）
curl -sk --noproxy '*' -i "https://<HOST>/ssg/policy/disco?serviceoid=<OID>"
# → 401

# 不存在的 OID
curl -sk --noproxy '*' -i "https://<HOST>/ssg/policy/disco?serviceoid=00000000000000000000000000000000"
# → HTTP/2 500 text/plain
#   Error: Service not found (00000000000000000000000000000000)
```

### 4) 阴性基线（必做，排除统一拦截层）
```bash
curl -sk --noproxy '*' -i https://<HOST>/artx-nonexistent-9ad2bb340f23
```
判据：Layer7 对未映射路径返回
```http
HTTP/2 500  text/xml
<soapenv:Fault>
  <faultstring>Policy Falsified</faultstring>
  <faultactor>https://<HOST>:8443/artx-nonexistent-...</faultactor>
</soapenv:Fault>
```
`/restman/` 的 401 与这个 500 明显不同 → 不是"全站统一拦截"造成的假阳性。

### 5) 同宿主业务面确认
```bash
curl -sk --noproxy '*' -i https://<HOST>/<业务前缀>/
# 例：400 application/json {"erro":"400","mensagem":"API Key não encontrada"}
```

## 判据小结
管理面暴露成立需同时满足：
1. `/restman/` 返回 401 且带 `l7-policy-url`（内含 `:8443` 与 `serviceoid=`）；
2. `/restman/1.0/*` 子路径同为 401 而非 404；
3. 随机不存在路径返回 `Policy Falsified` 500（阴性对照）；
4. 可选：serviceoid 存在/不存在返回 401/500 差分。

## 失败时的常见原因
| 现象 | 原因 / 处置 |
|---|---|
| 拿到 HTML 代理页 / 连接被重置 | 走了系统代理，`--noproxy '*'` 或 `--resolve` 直连边缘 |
| 404 而不是 401 | 该实例未映射 `/restman/`，或改了 context path |
| 401 但没有 `l7-policy-url` | 可能不是 Layer7（普通 nginx basic auth 等），看 server 头与 500 错误体形态再判 |
| 全站都 401 | 先做随机路径阴性对照，确认不是边缘统一拦截 |
| 500 "Service not found" 但 OID 是从头里拿的 | OID 是策略服务 ID，不是 restman 用户；确认 URL 编码无误 |

## 影响与后续
- 泄露内部管理端口、策略服务 OID、管理 API 树形状与产品指纹，可用于后续凭据面/弱口令/已知 CVE 的定向尝试。
- 管理接口不应暴露在公网；应只在内网/VPN 后，或至少去掉 `l7-policy-url` 头。
- 拿到 401 不要直接下"可未授权管理"的结论，也不要当成认证绕过上报。