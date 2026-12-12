# 用 404 响应体差分定位「前缀级独立老 vhost」：nginx/1.10.3 版本泄露 + PHP-FPM 执行面暴露

## 为什么值得单独记
主站经 Cloudflare，根路径一切正常、`Server: cloudflare`，看不出任何技术栈细节。
但某个**路径前缀**（本例 `/ref`）被反代到一台**完全独立的老源站**：它的 404 是 nginx 原生错误页，
页脚直接印 `nginx/1.10.3`（2016 年版本），且该 vhost 挂着 PHP-FPM（`.php` 请求回 16B `File not found.`）。

判据不是「Server 头」，而是**同一域名下不同前缀的 404 响应体彼此不同** —— 这是识别「前缀级 vhost/legacy 栈」的通用打法，
适用于任何「主站现代化、某个渠道/推广/短链前缀仍是十年前老机器」的站群。

## 前置条件
- **必须 `curl --noproxy '*'` 直连**（本类目标经本地 mitmproxy 会 TLS 握手失败 → 全阴性假结论）；
- 带浏览器 UA 稳定复现；
- 零凭据，全部只读 GET。

## 复现
```bash
H='https://<target>'
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36'
C="curl -sS -k --noproxy '*' -A $UA"

# ① 主判据：可疑前缀的 404 页脚带版本
$C -D - "$H/ref/zzz/qqq" -o ref404.html -w 'code=%{http_code} size=%{size_download}\n'
grep -oE 'nginx/[0-9.]+' ref404.html      # 期望 nginx/1.10.3

# ② 同路径换后缀 → 响应体骤变，说明 .php 被交给 PHP-FPM
$C -D - "$H/ref/123/index.php" -o php.out -w 'php  %{http_code} %{size_download}\n'
$C -D - "$H/ref/123/index.html" -o html.out -w 'html %{http_code} %{size_download}\n'
cat php.out                                # "File not found."（16 字节，PHP-FPM 默认 script-not-found）
wc -c html.out                             # ~571 字节 nginx 原生 404

# ③ 阴性对照：其它前缀必须是另一套 404（不同字节数 / 无版本号）
for p in /visit/zzz /zzz/qqq /index.php; do
  $C -o o.html -w "$p %{http_code} %{size_download}\n" "$H$p"
done

# ④ 首段路由枚举（33 个候选，路径统一 /<seg>/zzqq9931/x），只按 404 体字节数分桶
for s in ref go out track click r aff visit redirect link jump api static assets admin panel backend; do
  $C -o s.html -w "$s %{http_code} %{size_download}\n" "$H/$s/zzqq9931/x"
done
```

## 判据
1. `/ref/...` 的 404 页脚出现 `nginx/<version>`（本例 **1.10.3**，571B 老式 nginx 错误页）；
2. 同前缀下 `.php` 返回 **16B `File not found.`**，而 `.html` 同路径返回 571B nginx 原生 404
   —— 只换后缀响应体就变 ⇒ `.php` 被路由到 PHP-FPM 而非 nginx 直接 404；
3. 同域其它前缀的 404 **字节数完全不同**（本例 `/visit/zzz` = 548B 无版本号；`/zzz/qqq` = 23923B Astro 页；`/index.php` = 126B 另一套默认页）
   ⇒ 排除「Cloudflare 统一响应」，坐实 `/ref` 是独立 vhost/location；
4. 33 个候选首段里只有 `/ref` 回 571B 带版本的老 nginx、`/go` 回 302、`/visit` 回 548B 无版本 —— 其余 30 个均 23923B Astro 404。

## 本实例实测矩阵
| 请求 | 结果 |
|---|---|
| `GET /ref/zzz/qqq` | 404 / 571B / 页脚 `<hr><center>nginx/1.10.3</center>` / `Server: cloudflare` |
| `GET /ref/123/index.php` | 404 / **16B `File not found.`**（PHP-FPM） |
| `GET /ref/123/index.php5` | 404 / 571B（未映射到 FPM，只有 `.php` 被交给 FPM） |
| `GET /ref/123/index.html` | 404 / 571B（nginx 原生 404） |
| `GET /visit/zzz` | 404 / 548B / 页脚仅 `nginx`（无版本） |
| `GET /zzz/qqq` | 404 / 23923B（Astro 站错误页） |
| `GET /index.php` | 404 / 126B（另一套 nginx 默认页） |
| `GET /roundcube/index.php` | 200 / 5504B（同域另有 PHP 应用，旁证 FPM 在位） |

## 拿到之后做什么
- 版本 → 资产画像：`nginx/1.10.3` 属 2016 年发布线，先对照该版本是否存在可用 n-day；
  单凭版本不构成 RCE，价值在「同源同构建舰队」归并与加固缺口证据。
- PHP-FPM 面 → 顺 `/?file=`、`/index.php?s=` 一类老式 PATH_INFO 参数摸，并谨记
  **CVE-2019-11043 对现代 PHP(7.4+/8.x) 无效**，且需 `fastcgi_split_path_info` 配错 + try_files 缺失 —— 先跑版本判据再决定是否值得打。
- 该 `/ref` 前缀通常是渠道/推广短链落点，值得继续摸它的其它老应用（统计、跳转、落地页模板）。
- 同机其它前缀往往还有未加固旁站（`/roundcube` 这类），顺 404 分桶结果逐个看。

## 影响与定级
low（本条）：仅版本指纹 + 执行面存在性泄露，无认证绕过、无代码执行。
真实价值是**侦察判据**：证明该域名下有多套异构源站，后续攻击面应针对 `/ref` 这条老栈单独评估。

## 失败原因速查
| 现象 | 原因 |
|---|---|
| 全是同一个 404 页 | 该前缀没有独立 vhost（CDN 统一回源）；换前缀继续试，别下「无泄露」结论 |
| 000 / TLS EOF | 走了本地/平台代理，加 `--noproxy '*'` |
| `.php` 回 571B 而不是 16B | 该 vhost 没挂 FPM，或 PHP 处理被 try_files 挡住 |
| 页脚只有 `nginx` 无版本 | 该块 `server_tokens off` |
| 404 页脚被 CDN 缓存替换 | 加随机路径 + 随机 query，看 `cf-cache-status` |