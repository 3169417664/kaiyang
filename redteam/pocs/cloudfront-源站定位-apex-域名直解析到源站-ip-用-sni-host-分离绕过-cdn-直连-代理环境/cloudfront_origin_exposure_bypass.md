# CloudFront 源站暴露：apex 直解析源站 IP + SNI/Host 分离直连绕过 CDN

## 0. 结论与判据总览

对外站点（本例 www.<domain>）CNAME 到 `*.cloudfront.net`，但它的 **apex 域名**（<domain>）以及部分兄弟子域
**不过 CDN，直接 A 记录到源站公网 IP**。该 IP 在公网 443 可达，源站只按 Host 做 vhost 路由，
**无回源密钥头 / 无边缘 CIDR 白名单 / 无 Referer / 无 mTLS**。

于是任意公网客户端以 `SNI=<apex>` + `Host=<业务子域>` 直连，即可取到与经 CloudFront **逐字节一致**的生产内容：
CloudFront 的 WAF、限速、地理封禁、边缘缓存/路径策略全部失效。

判据（三条同时成立才算确证）：

| # | 现象 | 排除的可能 |
|---|---|---|
| 1 | 直连响应 **200** 且正文 md5/字节数 == 经 CDN 同一 URL 的响应 | 命中另一台机器/另一个 vhost |
| 2 | 直连响应头**无** `via` / `x-amz-cf-id` / `x-cache` / `age`，只有 `Server: nginx`（可能带源站自有头如 `X-Nd-Cache: 176`） | 请求实际仍走了 CDN |
| 3 | 改 Host 为非业务域名 → 301 回业务域名（Host 规范化），说明源站确实在处理该 vhost | 只是打了某个默认站点 |

> 注意：`X-Nd-Cache` 这类头是**源站自己发**的、CloudFront 会原样透传，所以它**不能**用来区分“走了 CDN / 直连源站”。
> 区分只看 `via` / `x-amz-cf-id` / `x-cache` / `age` 的有无。

定级：若敏感路径字典在源站与 CDN 两端返回**完全一致**（无源站独有源码/备份/配置），则暴露的实际影响仅为
“绕过边缘防护直连源站”，定 **low**；一旦出现源站独有的可读文件/可写面/目录列举，再升级评估。

## 1. 前置条件

- 目标子域 `www.<domain>` 的 DNS 为 CNAME → `*.cloudfront.net`（说明业务确实挂了 CloudFront）
- apex `<domain>`（或任一兄弟子域）A 记录直接指向源站 IP —— 本例**无需任何信息搜集**即可从公共 DNS 拿到
- 源站 443 对公网开放（80 端口策略可能不同，本例 80 对本出口返回 402，不影响结论）
- 无需任何凭据 / 会话 / Cookie
- 请求间隔建议 ≥ 4s，避免触发源站限速

## 2. 复现步骤

### 2.1 定位：区分“CDN 边缘”与“源站”

```bash
nslookup eudemons.com        # 期望：单一 A → 源站 IP（本例 47.90.174.7）
nslookup www.eudemons.com    # 期望：CNAME d3ustdit022rzu.cloudfront.net → 3.175.214.x
```

判断：解析出 `cloudfront.net` 的是边缘；解析出裸 IP 且**不属于**该 CloudFront 分配段的，基本就是源站候选。

### 2.2 经 CDN 取基线（记下头特征与 md5）

```bash
curl -sk -D cdn.hdr -o cdn.html "https://www.<domain>/<path>"
md5sum cdn.html
grep -iE 'via|x-amz-cf-id|x-cache|age|server' cdn.hdr
```

期望：`HTTP/2 200`、`via: 1.1 ...cloudfront.net`、`x-amz-cf-id: ...`、`x-cache: Hit from cloudfront`，
并记下 `Content-Length` 与 md5 作为后续比对基准。

### 2.3 直连源站（关键一步：SNI 与 Host 分离）

```bash
# URL 用 apex（SNI 随之为 apex，泛域名证书可覆盖），Host 头设成业务子域
curl -sk -D orig.hdr -o orig.html -H "Host: www.<domain>" \
     "https://<apex>/<path>"
md5sum orig.html
grep -iE 'via|x-amz-cf-id|x-cache|age|server|content-length' orig.hdr
```

期望：`HTTP/1.1 200 OK`、`Server: nginx`、`Content-Length` 与 2.2 相同、md5 **完全相同**，
且头里**没有** via/x-amz-cf-id/x-cache/age。

等价的直连写法（有直连出口时）：

```bash
curl -sk --noproxy '*' --resolve www.<domain>:443:<ORIGIN_IP> "https://www.<domain>/<path>"
```

### 2.4 Host 规范化与端口策略（排除“默认站点”误判）

```bash
# 非业务 Host 应被规范化跳转，而不是返回任意内容
curl -sk -D - -o /dev/null -H "Host: evil.example.com" "https://<apex>/<path>"
#   期望 301 + Location: https://www.<domain><path>

# 80 端口单独看：本例 nginx 直接 402/160B，说明只放 443
curl -s -D - -H "Host: www.<domain>" "http://<ORIGIN_IP>/<path>"
```

若非业务 Host 返回的是该站内容（而不是默认页/跳转），说明源站根本没有 server_name 限制，
直连面更大，但结论方向不变。

### 2.5 源站是否藏着 CDN 未暴露的东西（定级必做）

```bash
for p in /.git/config /.svn/entries /.env /web.config /backup.zip /admin/ \
         /ueditor/ /phpinfo.php /sitemap.xml /server-status; do
  printf '%-18s ' "$p"
  curl -sk -o /dev/null -w '%{http_code} %{size_download}\n' \
       -H "Host: www.<domain>" "https://<apex>$p"
  sleep 4
done
```

拿同一组路径再经 CDN 跑一遍，做**三态对比**（源站 / CDN / 差异）：
只有“源站 200 而 CDN 非 200”才算源站独有资产。本例 27 条敏感路径双端零分叉
（全部 302/138B → `https://www.<domain>/error/`；`/en/images/`、`/cn/news/26-7-14/` 双端均 403/146B 且 md5 相同），
故定 low。

## 3. 判据汇总

- **成立（源站暴露、CloudFront 可绕过）**：2.3 返回 200 + 正文 md5 == CDN 版，且响应头无边缘标记。
- **不成立 / 需换路**：
  - apex 也 CNAME 到 CDN → 该域名不是源站，去 crt.sh / 证书 SAN / 历史 DNS 找真正直连的子域；
  - 直连返回 `403/146`（nginx 默认页）→ 打到的是 default server，Host 没对上该 vhost；
  - md5 不同 → 命中的不是同一后端（多源站/灰度/多机房）。

## 4. 常见失败原因（都是踩过的坑）

1. **代理出口让 `--resolve` / `--connect-to` / `--noproxy` 失效**：CONNECT 由代理解析域名，`--resolve` 的 IP 映射不生效，
   表现为 `000` 或连到 CDN。此时改成 **URL 写 apex 域名 + `-H "Host: 业务子域"`**，SNI 与 Host 天然分离，
   而泛域名证书通常覆盖 apex，TLS 也合法。
2. **HTTPS 直接打 IP 时 SNI=IP**：源站无对应 server block 会返回默认页或 403/146，看起来“打不通”。
   要么用 apex 域名做 URL（保留合法 SNI），要么用 IP + 正确 Host，判断依据永远是**带正确 Host 的响应**。
3. **拿 `X-Nd-Cache` 之类头判断是否经过 CDN**：错。这类头是源站发出、CloudFront 透传的。
   只看 `via` / `x-amz-cf-id` / `x-cache` / `age`。
4. **本地 HTTP 代理按 Host 分流**：用 `Host: 某域名` 打 `http://IP` 时，代理可能把请求转去别的主机，
   制造“命中源站”的假象。用 `-w '%{remote_ip}'` 核对真实对端，或直连出口复核。
5. **只比正文不比头**：正文一致可能是缓存了同一份静态资源；必须同时确认直连响应没有边缘头。
6. **只跑一条路径就下结论**：多跑几条（首页、静态图、错误页、403/404 页）再做 md5，错误页指纹一致同样是强证据。
7. **定级拍脑袋**：不做敏感路径三态对比就给 high 是虚高；本例零分叉就是 low。

## 5. 实测样例（2026-11-10 task#13）

- `nslookup eudemons.com` → **47.90.174.7**；`nslookup www.eudemons.com` → CNAME `d3ustdit022rzu.cloudfront.net` → 3.175.214.x
- 经 CDN：`GET https://www.eudemons.com/cn/news/260729-pack.shtml` → `HTTP/2 200`，13099B，
  md5 `60cfad4d47852c9e0e605690abbde285`，头含 `via: 1.1 ...cloudfront.net`、`x-amz-cf-id`、`x-cache: Hit from cloudfront`、`X-Nd-Cache: 176`
- 直连源站：`curl -H "Host: www.eudemons.com" https://eudemons.com/cn/news/260729-pack.shtml` →
  `HTTP/1.1 200`，13099B，**同一 md5**，仅 `Server: nginx` + `X-Nd-Cache: 176`，无 via/x-amz-cf-id/age
- Host 规范化：`Host: evil.example.com` → `301/162B`，`Location: https://www.eudemons.com/cn/news/260729-pack.shtml`
- 80 端口：`http://47.90.174.7/`（Host: www.eudemons.com）→ `402 Payment Required / 160B`（nginx）
- 敏感路径：27 条双端一致（302/138B → `/error/`），`/en/images/`、`/cn/news/26-7-14/` 双端 403/146B 同 md5 ⇒ 零分叉
- 结论：CloudFront 边缘可被完全绕过，但未拿到源站独有文件 ⇒ **low**
