# 源站直连暴露（AWS Global Accelerator 型）—— 定位、验证、边界

## 0. 适用面
- 目标站在 CDN / 边缘 WAF 后面（限速、人机挑战、fl_js/fp 脚本、按 IP 封禁）。
- 需要不受边缘干扰地做探测、压测、复用已验证的 API 结论。
- 白标交易所/博彩这类"一套后端挂 N 个品牌域"的架构最容易命中。

## 1. 为什么是 Global Accelerator
- AWS Global Accelerator 每个 accelerator fixed 2 个静态 anycast IP（本环境常见 15.197.x.x、3.33.x.x 段）。
- 这 2 个 IP 是**长期不变**的，且不经 CloudFront 之类的七层层 —— 边缘 CDN 在前面是另一套（本环境是 shieldedges + 自有挑战）。
- 因此：域名 → GA IP 的解析链一旦被找到，等于永久拿到后端入口。

## 2. 找 IP 的四条路（按命中率排序）
1. **前端 bundle / config 硬编码**：`apiBase`、`wsUrl`、`static domain` 里常有直连 IP 或内部域名。
2. **同后端多品牌域归纳**：证书 SAN、CT 日志（crt.sh 按组织/O 名）、白标命名规律（同一模板换品牌前缀的域）。用一条指纹证明"同一构建"：
   - `/pro/p/app/conf` 的 sha256 一致；或
   - `/futures/fapi/market/v3/api-docs` 路径集零差集（仅 servers[0].url 不同）。
3. **证书 CN 是内部域**：源站证书常是 `*.pre.<internal>` 这类内网/预发域，拿它去 CT 反查会带出同 IP 的其他域。
4. **DNS 历史/被动 DNS**：命中率最低，且返回的多是 CDN 边缘，要做 CDN 误判排除。

## 3. 直连验证（关键：必须无代理）
本地 HTTP 代理会按 Host/SNI 分流，把请求转去 CDN，制造"Host 命中源站"的假象。**一律用裸 socket 或 `curl --noproxy '*'`。**

```bash
# 最小可用（裸 TLS，忽略证书）
python3 direct_probe.py 15.197.93.79 www.<frontend-domain> /pro/p/app/conf
```

判据：
- `HTTP/1.1 200 OK` + `Content-Length: 4654`；
- body `sha256` 与公网域名同路径一致 ⇒ 源站本体、且响应未经边缘改写。

## 4. 阴性对照（必须有，否则是误判）
| 对照 | 期望 | 含义 |
|---|---|---|
| `Host: <无关域>` | 548B nginx 默认 404 | 该 IP 走 vhost 路由，非泛解析；说明前面拿到的是真的 vhost |
| 同 IP 不带 SNI | 证书错误 / 默认站点 | 源站强制 SNI 分发 |
| 走公网域名 | 响应头含 `cf-ray`/`x-cache`/挑战 cookie | 证明两条链路不同，直连确实绕过了边缘 |

## 5. 直连后能干什么 / 不能干什么
- 能：无挑战、无限速地打全部业务 API；`v3/api-docs`（OpenAPI 全量路径）、`actuator/health` 等管理面直接可达。
- 不能：**应用层的 URI 前缀黑名单不会因为直连而消失**。本环境 `/futures/fapi/market/admin/symbol/all` 在源站仍返回 `55B {"code":-1,"msg":"ILLEGAL_REQUEST"}`；`%61dmin` 变体返回 `48B invalid_tenantId`（说明过滤器档位不同，但没拿到数据）。
  → 绕过边缘 ≠ 绕过应用授权；后续要走编码/路由变体类条目继续打。

## 6. 常见失败原因
1. 用了 curl 默认走代理 → 拿到 CDN 页面（响应头有 `server: cloudflare`/`cf-ray`）→ 换 `--noproxy '*'` 或裸 socket。
2. SNI 与 Host 不一致 → vhost 落到默认站，548B 404。
3. 开着证书校验 → `SSLError: certificate verify failed`（源站是内部域证书，必须关闭校验或单独信任）。
4. 端口非 443（部分后端另开 8443/8080），只打 443 会误判"已下线"。
5. 目标已上 IP 白名单 / mTLS → 直连返回 403 或握手失败，此时换其他 GA IP 或回到边缘路径。

## 7. 复现脚本 direct_probe.py

```python
#!/usr/bin/env python3
# 裸 TLS 直连源站，不走任何 HTTP 代理（代理会按 Host 分流造成误判）
import socket, ssl, sys, hashlib

def probe(ip, sni, path, port=443, timeout=10):
    ctx = ssl.create_default_context()
    ctx.check_hostname = False
    ctx.verify_mode = ssl.CERT_NONE
    raw = socket.create_connection((ip, port), timeout=timeout)
    s = ctx.wrap_socket(raw, server_hostname=sni)
    req = (f"GET {path} HTTP/1.1\r\n"
           f"Host: {sni}\r\n"
           f"User-Agent: Mozilla/5.0\r\n"
           f"Accept: */*\r\n"
           f"Connection: close\r\n\r\n")
    s.sendall(req.encode())
    buf = b""
    while True:
        d = s.recv(65536)
        if not d:
            break
        buf += d
    s.close()
    head, _, body = buf.partition(b"\r\n\r\n")
    print(head.decode("latin-1"))
    print(f"len={len(body)} sha256={hashlib.sha256(body).hexdigest()}")
    try:
        print(body[:2000].decode("utf-8", "replace"))
    except Exception:
        pass
    return head, body

if __name__ == "__main__":
    # usage: direct_probe.py <ip> <sni/host> <path> [port]
    ip, sni, path = sys.argv[1], sys.argv[2], sys.argv[3]
    port = int(sys.argv[4]) if len(sys.argv) > 4 else 443
    probe(ip, sni, path, port)
```

## 8. 与相邻条目的关系
- 证书 CN 反查源站（Cloudflare/HTTP.sys 场景）：见知识库 `id=94`。
- 网关 `ILLEGAL_REQUEST` 前缀黑名单的 `%61` 编码绕过：见 `spring-网关-illegal_request-前缀黑名单按原始-uri-字面匹配-单字符百分号编码-admi`。
- actuator / api-docs 泄露内容本身：见同族 `spring-actuator-prometheus-pct-encode-bypass-mongodb-topo-ad`、`mgbx-whitelabel-springdoc-admin-feign-205-endpoints-unauth`。
