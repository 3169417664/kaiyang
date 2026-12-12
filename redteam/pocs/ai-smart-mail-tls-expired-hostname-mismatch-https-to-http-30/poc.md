# mail.ai-smart.io 证书过期/主机名不匹配 + nginx 301 降级到 http

> 场景：DEP Docs 文档站 vhost（192.238.254.20:443），只读判定，无需任何凭据。
> 证据等级：task#276 / finding#589 verified，2026-11-10 17:54 UTC 独立复测一致。

## 0. 前置

```bash
HOST=mail.ai-smart.io
getent hosts "$HOST"          # 记录解析结果，确认可达（本例 192.238.254.20）
unset http_proxy https_proxy all_proxy HTTP_PROXY HTTPS_PROXY ALL_PROXY
# curl 一律 --noproxy '*'；openssl 不受代理影响
```

若目标是 CDN 前置而需判源站，用 `curl --resolve <HOST>:443:<源站IP>` 或 `openssl s_client -connect <源站IP>:443 -servername <HOST>`。

## 1. 证书是否过期（标准校验必须失败）

```bash
echo | openssl s_client -connect "$HOST":443 -servername "$HOST" -verify_return_error 2>&1 \
  | grep -iE 'verify|subject'
```

实测回显：

```
verify error:num=10:certificate has expired
Verification error: certificate has expired
Verify return code: 10 (certificate has expired)
```

判据：
- `num=10` + `Verify return code: 10` ⇒ 证书已过期，判定成立。
- `num=62` ⇒ 主机名不匹配（日期正常也可单独立案）。
- `num=20/21` ⇒ 链不完整，不直接等于过期（需浏览器/`--cacert` 复核）。

## 2. 取 CN/SAN/有效期：确认不匹配 + 归属域

```bash
echo | openssl s_client -connect "$HOST":443 -servername "$HOST" 2>/dev/null \
  | openssl x509 -noout -subject -issuer -dates -ext subjectAltName
```

实测回显：

```
subject=CN = *.digitalecology.de
issuer=C = CN, O = Alibaba Cloud Computing Ltd., CN = Alibaba Cloud GCC R3 AlphaSSL CA 2023
notBefore=Jul 12 04:42:33 2025 GMT
notAfter=Aug 13 04:42:32 2026 GMT
X509v3 Subject Alternative Name:
    DNS:*.digitalecology.de, DNS:digitalecology.de
```

判据：
- SAN 中不含 `mail.ai-smart.io` ⇒ 主机名不匹配；
- `notAfter` 早于当前时间 ⇒ 过期；
- SAN 指向的运营方域（此处为证书原样内容，非扫描目标）可作归属/资产关联线索。

## 3. 正常客户端确实访问不了（风险可达）

```bash
curl -sS --noproxy '*' -o /dev/null -w 'code=%{http_code}\n' "https://$HOST/"; echo "curl_exit=$?"
```

实测：`code=000`，`curl_exit=60`（SSL certificate problem: certificate has expired）。
（60 也可能由主机名不匹配触发，用步骤 1 的 `num=10/62` 区分具体原因。）

## 4. 协议降级：缺尾斜杠路径 301 到 http://

```bash
curl -sk --noproxy '*' -D - -o /dev/null "https://$HOST/develop"
```

实测响应头：

```
HTTP/1.1 301 Moved Permanently
Server: nginx
Content-Type: text/html
Content-Length: 169
Location: http://mail.ai-smart.io/develop/
```

判据：
- 301 + `Location: http://` ⇒ https→http 协议降级；
- Location 主机名来自请求 Host ⇒ 附带的 Host 派生/反射面（可加 `-H 'Host: proof.example'` 只读验证，出现回显即同时构成开放重定向类问题，判定法见 kb 803 / kb 963）；
- **只看头**：不要 `-L`，不要向 Location 指向的主机发请求。

## 5. 备注

- 该站为文档站，业务敏感度低，定为 low；
- 用户要在浏览器里访问只能"忽略警告"，等于中间人防护被关闭；配合第 4 步的 http:// 跳转，构成 sslstrip 类降级的前提；
- 同族但不重复：sat.ai-smart.io /pledge 的 302 降级（kb 916，Spring Boot 应用层）、主域 Cloudflare 边缘 TLS1.0/1.1（kb 999）；
- 常见假阴性：忘加 `--noproxy '*'`（拿到代理页）、openssl 忘带 `-servername`（命中默认 vhost 的另一张证书）、用 `-k` 只看到 200 就下结论。