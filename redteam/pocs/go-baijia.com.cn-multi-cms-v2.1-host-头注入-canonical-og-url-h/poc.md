# go-baijia.com.cn（Multi-CMS v2.1）Host 头注入：canonical/og:url/hreflang/移动版 alternate 5 处反射（缓存投毒链不闭合，low）

## 漏洞定性
- vuln_class: host-header-injection
- 应用对 `/` 与 `/go/app/` 以 HTTP Host 头动态生成 5 处绝对 URL：canonical、og:url、hreflang zh-CN、hreflang x-default、移动版 alternate（自动拼 "m."+Host 前缀）
- 反射值原样回显：大小写未规范化（Host: GO-BAIJIA.COM.CN → 5 处保留注入大小写）；任意不存在子域均回显
- 前缀协议自适应：80 明文通道反射 http://，443 反射 https://
- 严重度 low：利用链不闭合（见"危害受限实测"），仅持有自定义 Host 通道的攻击者可见

## 前置条件
1. 能对 166.75.91.5:443 发自定义 Host 头的 HTTP 客户端（python3 socket / curl -H）。
2. 若本机经 mihomo/clash 类 sniffer 代理（会把 Host 重写回真实域名），需 SNI 借道：ClientHello SNI 固定 go-baijia.com.cn，仅换 HTTP Host 为变体（KB id=492 手法A）。浏览器用户直接复现不可行（无法改 Host）。
3. 限流纪律：请求间隔 ≥5s。

## 复现步骤与判据（4 步对照）
| # | 请求 | 判据 |
|---|------|------|
| 1 | CONNECT 166.75.91.5:443, TLS SNI=go-baijia.com.cn; `GET / HTTP/1.1` + `Host: go-baijia.com.cn` | 200 OK, body 54258B, `data-site="1356"`, canonical=go-baijia.com.cn, 无任何缓存头（出口干净基线） |
| 2 | 同通道 `GET /` + `Host: rand-h1.go-baijia.com.cn` | 200 OK, body 54298B(+40=5×8)：canonical/og:url/hreflang zh-CN/x-default = `https://rand-h1.go-baijia.com.cn/`，移动版 = `https://m.rand-h1.go-baijia.com.cn/`；其余 40+ 处仍硬编码 go-baijia.com.cn |
| 3 | 同通道 `GET /` + `Host: GO-BAIJIA.COM.CN`（大小写变体） | 200 OK, body 54258B，5 处保留响应内原样大小写；52 处 go-baijia.com.cn 基线全部同长度替换（大小写未规范化证明） |
| 4 | 80 端口 TCP 分片（首段仅发请求行绕本地 sniffer）`GET /` + `Host: rand-h2.go-baijia.com.cn` | 200 OK, body 54272B，canonical=`http://rand-h2.go-baijia.com.cn/`（http 前缀），不跳 301；`Host: go-baijia.com.cn` 同端口同路径才回 `301 Location: https://go-baijia.com.cn/` |

## 精确计数判据（body 长度差法）
- admin(+6字符) → 54288-54258=30=5×6
- rand-h1/rand-h2(+8) → +40=5×8
- 长度差恰为 5×len(变体增量) ⇒ 恰 5 处动态注入、其余 40+ 处硬编码
- 配合 Host:GO-BAIJIA.COM.CN 的 52 处基线对照可精确圈定 5 个动态位

## 危害受限实测（为什么定 low）
1. 无缓存层：全部 28 个响应 cache_hdrs={}（无 X-Cache/Age/Via/CF-Cache-Status/ETag，二次请求无命中特征）→ 缓存投毒子线关闭
2. 公网 DNS 无泛解析：Google DoH（dns.google/resolve）权威应答 admin/rand-h1/rand-h2/m.go-baijia.com.cn 全部 SOA Authority 无 A（NODATA），仅 www→166.75.91.5 → 第三方用户无法触发
3. 无 Location 跳转注入：443 全程无跳转；80 的 301→https 仅在 Host 精确=go-baijia.com.cn 时出现，泛子域 Host 直接 200 完整服务不跳转 → open redirect 关闭
4. X-Forwarded-Host/X-Host 全阴性；/login/ 与 //signup/ 无后端 → 密码重置投毒关闭

附带发现：80 明文上泛子域 Host 直接服务完整应用（含 /admin/login.php 200）→ 明文 canonical 注入面 + 明文后台登录面（配置分叉：仅精确主站 Host 才 301→https）。

## 证伪/升级条件
若后续出现 CDN/反代缓存层（响应带 Age/X-Cache）或 DNS 配置泛解析，危害立即升级为缓存投毒/域依赖劫持，需重新评级。

## 失败常见原因
- 经本地 mihomo/clash sniffer 代理：Host 被代理重写回真实域名 → SNI 借道（ClientHello SNI 固定真实域、HTTP Host 换变体）或 80 端口 TCP 分片
- 直接浏览器访问：Host 不可控 → 必须 socket/curl 级客户端
- 请求过密触发限流/风控：间隔 ≥5s
- body 长度差对不上 5×N：确认打的是 `/` 或 `/go/app/`（两路径各有 5 处动态位），对比前先解 gzip

## 证据存档
原始响应 i137/resp/03_H1_admin_root.raw、04_H2_rand_root.raw、29_B3_rand2_root80.raw、30_B4_admin_root80.raw（28+2 个响应全存档）；DoH 权威应答：www.go-baijia.com.cn→A 166.75.91.5，admin/rand-h1/rand-h2/m→SOA 无 A（NODATA）。
验证环境：2026-11-03 macOS 本机（Darwin arm64），python3 socket 经 mihomo 127.0.0.1:17890 CONNECT 166.75.91.5，TLS SNI 借道 + 80 端口 TCP 分片，间隔≥5s。