# thrill1111.com 子域接管面全阴性判定清单（2026-11-14, i2820）

## 方法
1. 子域全集 = 资产库 19 条去重 8 个 + subfinder -all + crt.sh CT 日志（%25.thrill1111.com，9 名含根域）+ dnsx 用 subdomain-20024.txt 2 万词表凭据强度验证 → 三源并集仍只有 8 个子域，无新增。
2. DNS dangling（纯只读）：dig 全子域 A/CNAME + 随机子域泛解析探针 + 根域 SOA/NS/MX/TXT；Cloudflare DoH (dns-query JSON) 交叉复核排除本机解析伪影。
3. HTTP 指纹：curl_cffi chrome131 trust_env=False（KB#5175 配方），每台 1-2 GET，间隔≥3.2s，对照七类接管指纹。

## 逐子域结果（全阴性）
| 子域 | DNS | HTTP 指纹 | 归属 | 接管判定 |
|---|---|---|---|---|
| www | CNAME→x.sni.global.fastly.net | 200 SPA, x-cache:HIT, title="Thrill: The Future of Crypto Casino & Sports Betting." | Fastly+自家 SPA | 在用，不可接管 |
| api | CNAME→x.sni.global.fastly.net | 403 Fastly Error 54113（bot challenge 页） | Fastly+Spring Boot 源站 | 域名已映射活跃服务，不可接管 |
| ws1-4 | CNAME→x.sni.global.fastly.net | 404 "404 page not found" text/plain（Go 源站特征响应，非 Fastly unknown domain） | Fastly+Go/Centrifuge | 源站存活，不可接管 |
| games-state | CNAME→x.sni.global.fastly.net | 404 S3 NoSuchKey(Key: index.html, RequestId PR41VNZHVBHGXPX8)；?list-type=2 同 NoSuchKey | Fastly 后置自有 AWS S3 桶 | NoSuchKey=桶存在（可认领需 NoSuchBucket），ListBucket 关闭，不可接管 |
| banners | CNAME→x.sni.global.fastly.net | 404 S3 NoSuchKey(Key: index.html, RequestId YWYP3FN0SZ2YF08F)；?list-type=2 同 NoSuchKey | Fastly 后置自有 AWS S3 桶 | 同上，不可接管 |

## 关键 DNS 事实
- 全部子域 CNAME 链 → x.sni.global.fastly.net（DoH Status=0 解析正常，CNAME 目标非 NXDOMAIN）→ 无 DNS 层 dangling。
- 随机子域探针 → NXDOMAIN：无泛解析记录（每子域单独配置）。
- 根域 NS=carol/jaxson.ns.cloudflare.com（Cloudflare 权威），无子区 NS 委托（无 dangling NS 线），无 MX 记录（无邮件类接管面）。

## SPA 同站注入位（DOM sink）grep 结果（/tmp/thrill/js 171 chunk + page.html）
- `thrill1111` 字面量在全部 chunk 中 0 出现（base 域运行时注入）；chunk 引用外部域仅 admin-avatars.thrill.com / api.thrill.com / games-state.thrill.com（原版域，运行时换）/ cdn.originals.thrill-games.com / cdn-gateway.securedepositform.com（Praxis）/ widget.intercom.io（第三方客服，跨站非同站）/ fonts.googleapis.com。
- addEventListener("message")（postMessage handler）：0；document.write：0；innerHTML 赋值：6 处全为 Svelte 框架内部模板解析/QR 库/createHTML 消毒路径，无外部输入直达 sink；location.href 赋值 2 处均为内部导航；window.location=：0；{@html}：0。
- 结论：主站 SPA 无可被同站子域投递内容并执行的注入位（即便未来某子域可注入，也需先有 XSS sink——当前不存在）。

## 对 finding #2819 的收口意义
#2819（CSRF 防护缺失，唯一缓解=SameSite=Lax）的唯一现实升级条件①「同站子域注入/接管」经本轮全量核验为阴性：8/8 子域 DNS+HTTP+指纹三层全部为 thrill 运营方自有 Fastly 服务，无 dangling、无可认领指纹（Fastly unknown domain / S3 NoSuchBucket / GH Pages / Heroku / CloudFront / Surge / Azure 全无）、SPA 无同站注入位。SameSite=Lax 单点缓解在当前 DNS/服务拓扑下继续成立。

## 证伪条件（触发任一需重跑本清单）
1. 新子域出现（CT 日志/被动源/资产库新增 *.thrill1111.com）——尤其指向第三方（S3/GH Pages/Heroku/Surge 等）的记录。
2. 任一现有子域 CNAME 目标变为 NXDOMAIN，或 HTTP 出现 "Fastly error: unknown domain: <域名>" / S3 NoSuchBucket。
3. 根域 NS 从 Cloudflare 迁出或出现子区 NS 委托。
4. 前端 chunk 新增 postMessage handler / innerHTML(外部输入) / document.write / {@html} 且输入可达。

## 原始证据
/opt/artex/data/tasks/21/i2820/{fp_probe.py,fp_results.json,listbucket.txt,subfinder.txt,crtsh.json,dnsx_brute.txt}