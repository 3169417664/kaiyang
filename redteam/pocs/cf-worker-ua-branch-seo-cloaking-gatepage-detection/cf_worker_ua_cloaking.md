# Cloudflare Worker 按爬虫 UA 分流（SEO 门页 / content cloaking）

## 0. 一句话结论
目标在 Cloudflare 边缘有 Worker，按 `User-Agent` 是否命中爬虫关键词分流：
- 普通浏览器 UA → 真实站（Vue/Vite SPA）
- Googlebot / Bingbot / Baiduspider → Worker **现场生成**的英文 SEO 门页（~16–18KB），与真实业务完全无关
- 真实静态对象（OSS 映射到的路径）→ 仍返回真实对象（分流点在“对象映射之后、SPA 兜底之前”）

对渗透的影响：**用爬虫 UA 去“绕过 WAF / 拿真实内容”在这个站会拿到假站**；资产/漏洞探测必须先做 UA 矩阵对照，否则把门页当真实攻击面 = 假阳性，把 200 当业务存在 = 假阴性。

## 1. 前置条件
- 目标可达，无需账号 / Cookie / Token。
- 能指定出口（本机有 HTTP 代理时加 `--noproxy '*'`，否则代理可能按 Host 分流或改写回包）。
- 用 `--http1.1`（部分 CF 边缘对 HTTP/2 偶发 SSL EOF）。
- 准备一组 UA：真实 Chrome、Googlebot、Bingbot、Baiduspider、facebookexternalhit、curl/x.y、iPhone、MicroMessenger。

## 2. 探测脚本（UA 矩阵 + 路径变体 + 分支顺序）
```bash
#!/usr/bin/env bash
# 用法: bash cf_cloak_probe.sh https://<TARGET>
T=${1:?target}; T=${T%/}
REAL_UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'
GB='Mozilla/5.0 (compatible; Googlebot/2.1; +http://www.google.com/bot.html)'
BING='Mozilla/5.0 (compatible; bingbot/2.0; +http://www.bing.com/bingbot.htm)'
BAIDU='Mozilla/5.0 (compatible; Baiduspider/2.0; +http://www.baidu.com/search/spider.html)'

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
probe fbexternal  /              "facebookexternalhit/1.1"
probe curlua      /              "curl/8.9.1"
probe iphone      /              "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1"
probe wechat      /              "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) MicroMessenger/8.0.49"
probe gb_news     /news          "$GB"     # 任意业务路径
probe gb_rand     "/$RAND"        "$GB"     # 不存在路径 → 是否统一兜底
probe gb_realobj  /<oss-prefix>/<host>.json "$GB"  # 已知真实对象，验证分支顺序
```

## 3. 判据（三条同时成立才算 cloaking）
1. **差异**：同一路径，浏览器 UA 与爬虫 UA 的响应字节数 / md5 完全不同（本例 3375B vs 16865B）。
2. **Worker 直出**：爬虫 UA 响应头含 `Server-Timing: …;cf-worker=<ms>;origin=0`，`Server: cloudflare`，`Cache-Control: no-cache`，且**没有** `x-oss-*` 头。
3. **门页特征**：正文含唯一构建注释 `<!-- v:<token> -->`、`<title>Welcome</title>`、`SoftwareApplication` / `FAQPage` / `BreadcrumbList` 等 JSON-LD，导航链向大量站内伪页面（/games、/blog、/arcade-games、/affiliate…），但页面无任何真实业务数据 / script src。

补充判据：
- **白名单而非任意非浏览器**：Bingbot / Baiduspider 与 Googlebot 同 md5；facebookexternalhit、curl、iPhone、微信 UA 仍返回真实页面。
- **统一兜底**：不存在的随机路径在爬虫 UA 下也 200 + 同模板门页（真实站点通常是 SPA 200 兜底，注意用字节数+marker 区分）。
- **分支优先级**：已知真实对象路径（OSS 映射）在爬虫 UA 下仍返回原 JSON（`X-Oss-Object-Type: Normal`）→ 门页分支位于对象映射之后、SPA 兜底之前。

## 4. 实测样例（u99.com，2026-11-10 15:34–15:48 UTC）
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

门页首部：
```html
<!DOCTYPE html>
<html lang="en">
<head>
  <!-- v:1dvkuk -->
  <meta charset="UTF-8">
  <title>Welcome</title>
  …
  <meta property="og:url" content="https://<host>/">
  <link rel="canonical" href="https://<host>/">
  …
```
门页响应头关键字段：
```
Server: cloudflare
Server-Timing: cf-edge=47;cf-worker=187;origin=0
Cache-Control: no-cache
Content-Type: text/html;charset=UTF-8
（无 x-oss-* 头）
```

## 5. 常见失败 / 误判原因
- **HTTP/2 偶发 SSL EOF**：全程 `--http1.1`。
- **本地代理污染**：代理按 Host 分流或改写回包 → `--noproxy '*'` 直连；至少校验响应里确有 `Server: cloudflare` / `cf-ray`。
- **缓存**：门页带 `no-cache`，但真实站基线可能命中 CDN 缓存；对比要在同一时刻成对发。
- **门页 md5 不稳定**：按路径/时间种子变体时 md5 会变，改用“marker + title + JSON-LD 类型 + 无 script src”结构判据。
- **只测一个 UA 就下结论**：必须带负对照（浏览器 UA + facebookexternalhit/curl），否则分不清是 cloaking 还是全站挂维护页/统一错误页。

## 6. 影响与后续
- 现实影响：搜索引擎索引到的是与用户所见完全不同的伪造内容（SEO 门页 / 品牌劫持 / 规避人工审查），但不含凭据、接口或资金链路，**不构成可直接变现的漏洞**。
- 渗透侧价值：确认目标边缘存在“按请求特征分流渲染”的 Worker；若后续要打，应沿着 Worker 的路由/缓存/对象映射逻辑继续（如对象 key 规则、缓存键、路径规范化差异），而不是在门页上做接口枚举。
- 严禁把爬虫 UA 下的门页当作目标真实站点做指纹、目录扫描或漏洞验证。