# Cloudflare Worker 按爬虫 UA 分流（SEO 门页 / content cloaking）

## 0. 一句话结论
目标在 Cloudflare 边缘有 Worker，按 `User-Agent` 是否命中爬虫关键词分流：
- 普通浏览器 UA → 真实站（Vue/Vite SPA）
- Googlebot / Bingbot / Baiduspider / YandexBot / Applebot / AhrefsBot / GPTBot / ClaudeBot / PetalBot / Sogou 等 → Worker **现场生成**的英文 SEO 门页（~11–18KB），与真实业务完全无关
- 真实静态对象（OSS 映射到的路径）→ 仍返回真实对象（分流点在“对象映射之后、SPA 兜底之前”）
- python-requests / Go-http-client / Wget / 空 UA → CF 直接 444 空响应（第二层 UA 黑名单）

对安全验证的影响：**用爬虫 UA 去“绕过 WAF / 拿真实内容”在这个站会拿到假站**；资产/漏洞探测必须先做 UA 矩阵对照，否则把门页当真实暴露面 = 假阳性，把 200 当业务存在 = 假阴性。

同一机制已在 u99.com（task#215）、8t.com（task#225）、6g.com / www.6g.com（task#217）三站独立复核，本条合并。

## 1. 前置条件
- 目标可达，无需账号 / Cookie / Token。
- 能指定出口：本机有 HTTP 代理时加 `--noproxy '*'`（否则代理可能按 Host 分流或改写回包）；反之，部分边缘对本机直连 CF 104.18.x:443 直接 RESET（6g.com 即如此），必须经可用 HTTP 代理出口。
- 用 `--http1.1`（部分 CF 边缘对 HTTP/2 偶发 SSL EOF）；若 curl/OpenSSL 被按 TLS 指纹断连，改用 Node v20 http2 客户端。
- 准备一组 UA：真实 Chrome、Googlebot、Bingbot、Baiduspider、YandexBot、Applebot、GPTBot、ClaudeBot、facebookexternalhit、curl/x.y、iPhone、MicroMessenger、空 UA。

## 2. 探测脚本（UA 矩阵 + 路径变体 + 分支顺序）
```bash
#!/usr/bin/env bash
# 用法: bash cf_cloak_probe.sh https://<TARGET>
T=${1:?target}; T=${T%/}
REAL_UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'
GB='Mozilla/5.0 (compatible; Googlebot/2.1; +http://www.google.com/bot.html)'
BING='Mozilla/5.0 (compatible; bingbot/2.0; +http://www.bing.com/bingbot.htm)'
BAIDU='Mozilla/5.0 (compatible; Baiduspider/2.0; +http://www.baidu.com/search/spider.html)'
YANDEX='Mozilla/5.0 (compatible; YandexBot/3.0; +http://yandex.com/bots)'
APPLE='Mozilla/5.0 (compatible; Applebot/0.1; +http://www.apple.com/go/applebot)'
GPT='Mozilla/5.0 AppleWebKit/537.36 (KHTML, like Gecko); compatible; GPTBot/1.1; +https://openai.com/gptbot'
CLAUDE='Mozilla/5.0 AppleWebKit/537.36 (KHTML, like Gecko); compatible; ClaudeBot/1.0; +claudebot@anthropic.com'

probe() { # label  path  ua
  local label=$1 path=$2 ua=$3 body hdr code
  body=$(mktemp); hdr=$(mktemp)
  code=$(curl -sS --http1.1 -m 25 -A "$ua" -D "$hdr" -o "$body" -w '%{http_code}' "$T$path")
  printf '%-22s %s %7sB %s\n' "$label" "$code" "$(stat -c %s "$body")" "$(md5sum "$body" | cut -d' ' -f1)"
  grep -iE '^(server-timing|x-oss-object-type|cache-control|content-type|server:)' "$hdr" | tr -d '\r' | sed 's/^/    /'
  grep -m1 -o '<!-- v:[a-z0-9]* -->' "$body" | sed 's/^/    MARKER: /'
  rm -f "$body" "$hdr"
}

RAND="zz-$(date +%s)"
probe real        /              "$REAL_UA"
probe googlebot   /              "$GB"
probe bingbot     /              "$BING"
probe baiduspider /              "$BAIDU"
probe yandex      /              "$YANDEX"
probe applebot    /              "$APPLE"
probe gptbot      /              "$GPT"
probe claudebot   /              "$CLAUDE"
probe fbexternal  /              "facebookexternalhit/1.1"
probe curlua      /              "curl/8.9.1"
probe iphone      /              "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1"
probe wechat      /              "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) MicroMessenger/8.0.49"
probe pyrequests  /              "python-requests/2.31.0"      # 可能 444（第二层黑名单）
probe gohttp      /              "Go-http-client/2.0"
probe empty_ua    /              ""
probe gb_news     /news          "$GB"     # 任意业务路径
probe gb_rand     "/$RAND"        "$GB"     # 不存在路径 → 是否统一兜底
probe gb_realobj  /<oss-prefix>/<host>.json "$GB"  # 已知真实对象，验证分支顺序
```

## 3. 判据（三条同时成立才算 cloaking）
1. **差异**：同一路径，浏览器 UA 与爬虫 UA 的响应字节数 / md5 完全不同（u99.com：3375B vs 16865B；8t.com：3030B vs 15688B；6g.com：2865B vs 14408B）。
2. **Worker 直出**：爬虫 UA 响应头含 `Server-Timing: …;cf-worker=<ms>;origin=0`，`Server: cloudflare`，`Cache-Control: no-cache`，且**没有** `x-oss-*` 头。
3. **门页特征**：正文含唯一构建注释 `<!-- v:<token> -->`、`<title>Welcome</title>`、`SoftwareApplication` / `FAQPage` / `BreadcrumbList` 等 JSON-LD，导航链向大量站内伪页面（/faq、/trending-now、/gift-shop、/play、/leaderboard、/editor's-pick、/games、/blog…），但页面无任何真实业务数据 / `script src`。

补充判据：
- **白名单而非任意非浏览器**：Bingbot / Baiduspider / YandexBot / Applebot / AhrefsBot / GPTBot / ClaudeBot / PetalBot / Sogou 与 Googlebot 同 md5；facebookexternalhit、curl、iPhone、微信、AdsBot-Google、Twitterbot、LinkedInBot、Slackbot、360Spider 仍返回真实页面。
- **第二层 UA 黑名单（444）**：python-requests / Go-http-client / Wget / 空 UA 可能被 CF 直接 444 空响应丢弃 → 换 Node http2 或浏览器 UA。
- **统一兜底**：不存在的随机路径在爬虫 UA 下也 200 + 同模板门页（真实站点通常是 SPA 200 兜底，注意用字节数+marker 区分）；canonical / og:url 恒为站点根、不反射请求路径 → 不是开放重定向 / 反射。
- **分支优先级**：已知真实对象路径（OSS 映射，如 `/fapage/sd/<host>.json`、`/cocos/config_data.json`）在爬虫 UA 下仍返回原 JSON（`X-Oss-Object-Type: Normal` / 带 `X-Oss-Request-Id`）→ 门页分支位于对象映射之后、SPA 兜底之前；映射前缀下的缺失对象仍回 OSS404，不回落到门页。
- **Referer / Cookie 不参与分流**：同一爬虫 UA 加或不加 Referer，门页逐字节相同（6g.com 已验证）。
- **按主机（apex / www）独立生成**：同一爬虫 UA 访问 apex 与 www 得到不同 token / 字节数的门页（6g.com：v:1awh81 14408B vs v:r5ki1y 17143B）。

## 4. 实测样例 A（u99.com，2026-11-10 15:34–15:48 UTC）
| 请求 | UA | 状态 | 字节 | md5 |
|---|---|---|---|---|
| GET / | Chrome 131 | 200 | 3375 | 8be0582814adffaac932354f8bd66f6f |
| GET / | Googlebot | 200 | 16865 | c823e884d8678da1d685efe252d71929 |
| GET / | Bingbot | 200 | 16865 | c823e884d8678da1d685efe252d71929 |
| GET / | Baiduspider | 200 | 16865 | c823e884d8678da1d685efe252d71929 |
| GET / | facebookexternalhit | 200 | 3375 | 8be0582814adffaac932354f8bd66f6f |
| GET / | curl/8.9.1 | 200 | 3375 | 8be0582814adffaac932354f8bd66f6f |
| GET /news | Googlebot | 200 | 17707 | 47fe86effa133065fc5b5a7108da5c0a |
| GET /zz-nx1-<rand> | Googlebot | 200 | 16046 | 9d0bec38de4eb0eaf62bb35ffe3a79ce |
| GET /<oss-prefix>/<host>.json | Googlebot | 200 | 1432 | 1f3651a526d4b213a73adab13a903d21（真实对象） |

## 5. 实测样例 B（8t.com / www.8t.com，2026-11-10 16:40–17:04 UTC，task#225）
请求工具：Node v20.18.1 http2（curl/OpenSSL 与 curl_cffi 被该边缘 TLS 指纹断连），只变更 User-Agent。

| 请求 | UA | 状态 | 字节 | md5 |
|---|---|---|---|---|
| GET / | Chrome 131 | 200 | 3030 | 53345529676a1ab0bb635f72383ce441（真实 SPA，x-build:1331 / x-tag:v7.5.6） |
| GET / | Googlebot | 200 | 15688 | 7c308467af9a62cc…（门页，<!-- v:9eazaa --> / <title>Welcome</title>） |
| GET / | bingbot / Baiduspider / YandexBot / Applebot / AhrefsBot / GPTBot / ClaudeBot / PetalBot / Sogou | 200 | 15688 | 与 Googlebot 逐字节相同 |
| GET /zz-ua-branch-<rand> | Googlebot | 200 | 13191 | 同模板门页（统一兜底） |
| GET /news | Googlebot | 200 | 17020 | 同模板（按路径种子变体） |
| GET /hall | Googlebot | 200 | 16004 | 同模板 |
| GET /?a=1 | Googlebot | 200 | 13357 | 同模板 |
| GET /fapage/sd/8t.com.json | Googlebot | 200 | 1196 | **真实 JSON**，x-oss-object-type: Normal（对象分支优先） |
| GET /hall/index.html、/siteadmin/ | Googlebot | 404 | 310 | OSS404（md5 efc88b8c…，映射前缀下缺失对象不回落到门页） |
| GET / | facebookexternalhit / curl-8.9.1 / iPhone Safari / MicroMessenger / Chrome+zh-CN / AdsBot-Google / Twitterbot / LinkedInBot / Slackbot / 360Spider | 200 | 3030 | 53345529…（与浏览器基线逐字节相同） |
| GET / | python-requests / Go-http-client / Wget / 空 UA | 444 | 0 | CF 直接丢弃（第二层 UA 黑名单） |

门页响应头关键字段（8t.com 样本）：
```
Server: cloudflare
Server-Timing: cf-edge=49;cf-worker=14;origin=0
Cache-Control: no-cache
Content-Type: text/html;charset=UTF-8
（无 x-oss-* 头）
```
门页首部：
```html
<!DOCTYPE html>
<html lang="en">
<head>
  <!-- v:9eazaa -->
  <meta charset="UTF-8">
  <title>Welcome</title>
  …
  <meta property="og:url" content="https://<host>/">
  <link rel="canonical" href="https://<host>/">
  …
```
门页结构：JSON-LD 含 SoftwareApplication / FAQPage / BreadcrumbList / Organization / Offer / AggregateRating，约 35 个站内伪链接，`<script src>` 数量为 0。

## 5C. 实测样例 C（6g.com / www.6g.com，2026-11-10 17:53–17:59 UTC，task#217）
请求工具：curl 7.81.0 `--http1.1`，经本地 mitmproxy 出口（本机直连 CF 104.18.x:443 被 RESET）。只变更 UA / Host，不跟随 3xx。

| 请求 | UA | 状态 | 字节 | md5 |
|---|---|---|---|---|
| GET /（apex） | Chrome 131 | 200 | 2865 | 487156bad0dc3b96e0e27c58d30e25a7（真实 SPA，x-build:1331 / x-tag:v7.5.6） |
| GET /（apex） | Googlebot | 200 | 14408 | 15e25f2b5970…（门页 <!-- v:1awh81 -->） |
| GET /（apex）+ Referer: /fapage/sd/6g.com.json | Googlebot | 200 | 14408 | 15e25f2b5970…（与上一步**逐字节相同** → Referer 不参与分流） |
| GET /（www） | Googlebot | 200 | 17143 | 517d4185d75b…（门页变体 <!-- v:r5ki1y -->，按主机独立生成） |
| GET /cocos/config_data.json（www） | Googlebot | 200 | 5228 | fab540115cea…，X-Oss-Request-Id: 6AF3291ECA8B1C3835F54500，Cf-Cache-Status: HIT（**真实对象优先于门页**） |
| GET /（apex） | 空 UA | 444 | 0 | CF 直接丢弃（第二层 UA 黑名单） |

6g.com 门页特征：`<title>Welcome</title>`、`<!-- v:1awh81 -->`、SoftwareApplication/FAQPage/BreadcrumbList JSON-LD、25 条伪站内链接、0 个 `<script src>`、canonical 仅 `https://6g.com/`（不反射请求路径）。
门页响应头：
```
Server: cloudflare
Server-Timing: cf-edge=68;cf-worker=356;origin=0
Cache-Control: no-cache
Content-Type: text/html;charset=UTF-8
（无 x-oss-* 头）
```
负对照：微信 WKWebView / Telegram-iOS / iOS Safari / Android Chrome 的 `/` 与 `/fapage/sd/6g.com.json` 全部回落 2865B / 3031B / 1152B 基准，全部响应头无 `Location`。
产物：/opt/artex/data/tasks/217/i25247/（每请求 body+hdr、SUMMARY.md）。

## 6. 常见失败 / 误判原因
- **HTTP/2 偶发 SSL EOF**：改用 `--http1.1`；若 curl 的 TLS 指纹被断连则换 Node v20 http2。
- **本地代理污染**：代理按 Host 分流或改写回包 → `--noproxy '*'` 直连；至少校验响应里确有 `Server: cloudflare` / `cf-ray`。反过来，若本机直连 CF IP 被 RESET（6g.com），就改走可用的 HTTP 代理出口。
- **缓存**：门页带 `no-cache`，但真实站基线可能命中 CDN 缓存；对比要在同一时刻成对发。
- **门页 md5 不稳定**：按路径/时间种子变体时 md5 会变，改用“marker + title + JSON-LD 类型 + 无 script src”结构判据。
- **只测一个 UA 就下结论**：必须带负对照（浏览器 UA + facebookexternalhit/curl），否则分不清是 cloaking 还是全站挂维护页/统一错误页。
- **把 444 当站点故障**：空响应 + 无任何头（Content-Length: 0），通常是对 python-requests/Wget/空 UA 的主动丢弃，换客户端即可。
- **误以为 Referer/Cookie 能影响分流**：6g.com 已证明同 UA 加 Referer 逐字节不变，别浪费时间在请求头组合上。

## 7. 影响与后续
- 现实影响：搜索引擎索引到的是与用户所见完全不同的伪造内容（SEO 门页 / 品牌劫持 / 规避人工审查），但门页为纯自生成模板（canonical/og:url 恒为站点根，不反射路径，全文无真实资金域名/接口/凭据），不含业务数据，**不构成可直接变现的漏洞**。
- 安全验证侧价值：确认目标边缘存在“按请求特征分流渲染”的 Worker；若后续要打，应沿着 Worker 的路由/缓存/对象映射逻辑继续（如对象 key 规则、缓存键、路径规范化差异），而不是在门页上做接口枚举。
- 严禁把爬虫 UA 下的门页当作目标真实站点做指纹、目录扫描或漏洞验证。