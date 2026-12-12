# Cloudflare 前置站「无独立可寻址源站」证否清单

## 结论口径
只有同时满足下列三条，才写「疑似 CF Tunnel/Worker 托管、无独立可寻址源站」：
1. FOFA `cert="<domain>" && server!="cloudflare"` 与 `domain="<domain>" && server!="cloudflare"` 均为 0；
2. 至少 4 个独立被动 DNS/CT 源（crt.sh Identity、urlscan、mnemonic、rapiddns/subdomain.center）全部只返回 apex + 单层通配，无子域；
3. 每个非 CF 候选都必须用「双指纹」确权并逐一否证，不能留悬挂候选。

不得写「不存在源站」——只能说「未见独立可寻址源站」。

## 双指纹（本站实测有效）
- `/register/` → HTTP 500 + 857 字节 Apache 错误页（真实页面重写链路特有；虚构路径必须 404）
- 根页 `Last-Modified: Wed, 24 Jun 2026 09:03:00 GMT`
- 正对照：`curl --resolve <domain>:443:<CF anycast IP>` 必须同时命中两条，否则判据本身失效

## 候选否证的典型形态
- 主机商通配证书：`openssl s_client -servername <domain>` → `subject=CN=*.web-hosting.com`，SAN 无该域 ⇒ 与目标无归属关系（哪怕它在共享同一联盟参数 bta=xxxxx）
- FOFA 历史端口：`curl http://<IP>:<port>/` 直接 `connect:errno=111` ⇒ 快照失效，不能当阴性也不能当阳性
- 只有 163B / 类似占位页 + `server: LiteSpeed` + `x-turbo-charged-by` ⇒ 主机商默认 vhost

## 坑
- `icon_hash` 必须取页面真实 `<link rel="icon">` 指向的文件；本次 `/favicon.ico` 是 404/400B，真图标 `/assets/favicon_jtfqpj.jpg`（900B JPEG）。mmh3 三种口径：base64(含换行)=614837413（FOFA 口径，命中）、raw=-884159860（0 条）、b64 无换行=-1246042602（0 条）——**只算一种口径会把 0 结果误当阴性**。
- dnsdumpster 现用 honeypot 字段（`b_xxxx`）而非 csrfmiddlewaretoken，POST 直接吃 Cloudflare 403。
- certspotter 匿名 429、hackertarget 配额、threatminer 522、CIRCL 401、OTX 匿名 429、bufferover 域名下线：**一律记为「数据源不可用」**。