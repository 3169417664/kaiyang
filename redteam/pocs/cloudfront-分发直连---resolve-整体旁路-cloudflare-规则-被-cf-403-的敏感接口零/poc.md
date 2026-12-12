# 双 CDN 入口：CloudFront 直连旁路 Cloudflare 的访问控制

## 核心思路
很多站点历史上先接 CloudFront、后加 Cloudflare，两条入口**同时存活**。Cloudflare 上配的托管规则/WAF 只作用于 CF 那条路径；用 `--resolve` 把域名钉到 CloudFront 分发 IP（SNI 与 Host 仍是原域名）即可绕开 CF，直达源站。

## 前置条件
- 零凭据；`curl -sk --noproxy '*'`（走 mitm 代理会让 TLS/SNI 行为不可控）。
- 已知（或能找出）该域名的 CloudFront 分发 IP。
- 目标路径在 CF 侧被 403/挑战页拦截，且响应是 CF 拦截页（`server: cloudflare` + `cf-ray`）。

## 一、找 CloudFront 分发 IP
1. 历史 DNS / 证书透明日志（crt.sh）/ DNS 历史库里的旧 A 记录；
2. 页面里的静态资源域名（`*.cloudfront.net`）→ `dig` 取 A 记录；
3. 多解析器比对：CF 段通常是 `104.x/172.6x`，CloudFront 是 `143.204.x`、`13.32.x`、`18.6x` 等；
4. 同域名的 `cdn.` / `static.` / `img.` 子域常直接 CNAME 到 CloudFront。

## 二、两通道逐路径对照（判定表）
```bash
H='www.&lt;target&gt;'; P='/ucenter/api/code/send_sms_code'
curl -sk --noproxy '*' -D - -o /dev/null "https://$H$P" | head -8
# A) CF 通道：HTTP/2 403, 5669B, server: cloudflare, cf-ray: ...-FRA, <title>Attention Required! | Cloudflare</title>

curl -sk --noproxy '*' --resolve "$H:443:&lt;cloudfront-ip&gt;" -D - "https://$H$P"
# B) CloudFront 通道：HTTP/2 200, 71B, server: openresty, x-cache: Miss from cloudfront,
#    {"success":false,"code":500,"msg":"Request method 'GET' not supported"}
```
**判据三件套**（缺一不能定论）：
1. CF 通道是拦截页（含 `cf-ray`），CloudFront 通道是源站响应（`server: openresty` / `x-amz-cf-pop`）；
2. 源站响应带**方法级语义**：GET 与 POST 返回两种不同的 Spring 错误模型（`method not supported` vs `Internal Error`）—— 证明不是 CDN 统一兜底壳；
3. 同前缀未被 CF 规则命中的路径两通道**同构**（本例 `send_mail_code` 均为 200/54B）⇒ 差异专属于被拦路径。

## 三、边界对照（防止夸大）
- 需要鉴权的接口（`/ucenter/api/user_info`）在两通道均 401/0B ⇒ **只绕过 CF 层，不绕过源站鉴权**。
- CloudFront 前面可能还有 AWS WAF：扫敏感路径（`/.env`、`/phpinfo.php`、`/actuator/env`）会得到 `405/2.1KB + x-amzn-waf-action: captcha` 的挑战页 —— 这是**另一层**，与 CF 无关，不要混为一谈。
- 到源站 500 不等于业务成功：本例源站要求 `X-OURBIT-SIGN` 与设备指纹，未补齐前不能声称「已实现短信轰炸」。

## 四、失败常见原因
| 现象 | 原因 |
|---|---|
| CloudFront 通道也 403 且含 `cf-ray` | `--resolve` 没生效（代理劫持 DNS/走了 HTTP 代理） |
| CloudFront 通道 403 但无 `cf-ray`，有 `x-amzn-waf-action` | 命中 AWS WAF 挑战页（另一层，需换路径或换 UA） |
| 两通道都是同一个拦截页 | 目标只有一个入口，或 CF 在 CloudFront 之后 |
| 返回 421/400 Invalid Host | CloudFront 只接受其分配的域名，Host/SNI 必须保持原域名 |

## 五、修复
- 收敛为单一入口：CloudFront 侧限制只接受来自 CF 的回源（mTLS / 共享密钥头 / IP 白名单）；
- 或把源站安全组只放行 CDN 回源段；
- 敏感路径的访问控制必须做在**源站应用层**，不能依赖任一 CDN 的规则。

## 证据锚点
2026-11-12 20:48–21:02 GMT，ARTEX 执行机（Windows/Git Bash）curl 直连（`--noproxy '*'`）两通道逐路径对照；产物 `/root/artex/data/tasks/235/i120420/`（baseline.tsv、sweep2.txt、route_matrix.txt、diff2_results.txt）。