# 分享卡片 og:image / twitter:image 指向悬空 S3 桶（dangling cloud resource）

## 结论 / 适用面
站点 SSR（Next.js / 模板渲染）输出的社交分享元数据里，卡片图硬编码为对象存储直链，
而该桶在 S3 全球命名空间已无人注册（`NoSuchBucket`，区域与全局端点一致，无 301）。
任何第三方用自己的 AWS 账号创建同名桶并上传同名 key，即可让**分享预览**里显示验证者提供的图片
→ 品牌仿冒卡片 / 钓鱼引导（Twitter/X、Facebook、Telegram、Slack、IM 的 unfurl 均只取图，不执行脚本）。

与"邮件模板内嵌图悬空"是同一判定方法、不同引用面：这里被爬虫抓取的是 `<meta og:image>`，
影响面是**所有分享过该链接的用户**的预览卡片，而不是收件人。

## 前置
- 能出网 443；零凭据、零账号
- 执行机有系统代理 / TUN / fake-IP 时必须 `curl --noproxy '*'`（python `trust_env=False`、urllib `ProxyHandler({})`），
  否则 404/403 与 XML 体可能被中间层改写，判据全废
- 只读 GET/HEAD，串行 ≥1s；**不要 CreateBucket / PutObject**（会占用全局桶名，属对外写操作）
- RoE 口径：只能证明"桶名可被第三方认领"，不能写成"已接管"

## 步骤

### 0) 取引用（生产 HTML + 构建产物双向确认）
```bash
H=https://<HOST>
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/131.0 Safari/537.36'

# 多语言/多路由各抓一份，注意 gzip 体是否是 SSR 直出（curl 默认不解压，加 --compressed）
for p in / /zh/ /en/ /ko/ /zh/<深链路由一> /zh/<深链路由二>; do
  curl -sS --compressed --noproxy '*' -A "$UA" -o "live_$(echo "$p" | tr '/' '_').html" -w "%{http_code} %{size_download} $p\n" "$H$p"
done

grep -oE '<meta[^>]*(og:image|twitter:image)[^>]*>' live_*.html | sort -u
grep -oE 'https://s3[.-][^"'"'"' ]+' live_*.html | sort -u
```
再从前端构建产物确认是"写死的默认值"而不是接口下发：
```bash
# 下载主 chunk / app.js 后
grep -oE 'https://s3[.-][^"'"'"' )]+' app.js *.chunk.js | sort -u
# 找 getSocialImage / ogImage / shareImage 一类的 switch 分支，记录每个分支的默认 URL
```
两者一致（HTML 里的 meta 逐字等于构建产物里的常量）才算坐实。

### 1) 单键一击（主判据看 XML `<Code>`，不看状态码）
```bash
curl -sS --noproxy '*' -D - "https://s3.<REGION>.amazonaws.com/<BUCKET>/<KEY>"
```
```http
HTTP/1.1 404 Not Found
Content-Type: application/xml

<?xml version="1.0" encoding="UTF-8"?>
<Error><Code>NoSuchBucket</Code><Message>The specified bucket does not exist</Message>
<BucketName><BUCKET></BucketName><RequestId>...</RequestId></Error>
```

### 2) 区域 + 全局双打（决定"名字在全局是否未被占用"）
```bash
B=<BUCKET>; R=<REGION>
curl -sS --noproxy '*' -D - "https://s3.$R.amazonaws.com/$B/?location"
curl -sS --noproxy '*' -D - "https://s3.$R.amazonaws.com/$B/"
curl -sS --noproxy '*' -D - "https://s3.amazonaws.com/$B/"
```
判读表（缺一步都可能误判）：
| 现象 | 结论 |
|---|---|
| 区域与全局均 `404 NoSuchBucket`，且无 `301` / `x-amz-bucket-region` | 桶名全球未占用 ⇒ **可被第三方认领** |
| 全局 `301 PermanentRedirect` + `x-amz-bucket-region: xx` | 桶真实存在于别区 ⇒ 判死 |
| `403 AccessDenied` / `AllAccessDisabled` | 桶存在（私有）⇒ 判死 |
| `404 NoSuchKey` | 桶存在、对象缺失 ⇒ 判死（不可认领整桶） |
| `200` + `<ListBucketResult>` | 桶存在且可列 ⇒ 转"对象存储匿名列目录"另一条打法 |

### 3) 阴性 / 阳性对照（必须做）
```bash
curl -sS --noproxy '*' -o /dev/null -w '%{http_code}\n' "https://<KNOWN_EXISTING_BUCKET>.s3.amazonaws.com/"   # 期望 403
curl -sS --noproxy '*' -o /dev/null -w '%{http_code}\n' "https://$(openssl rand -hex 8).s3.amazonaws.com/"   # 期望 404
```
两者可区分，才能证明第 2 步的 404 是"不存在"而不是"随便什么都 404"。

### 4) 同一 SEO 组件的其它分支逐个过
分享图常按 category / tenant 分叉（首页卡、行情卡、NFT 卡、活动页卡）。把构建产物里
`getSocialImage` 类函数的**每个返回值**都提出桶名，各打一遍：
```bash
for u in \
  "https://s3.$R.amazonaws.com/<BUCKET_A>/seors/card_new.jpeg" \
  "https://s3.$R.amazonaws.com/<BUCKET_B>/common/xt-nft-dark.jpg"; do
  echo "== $u"; curl -sS --noproxy '*' -o /dev/null -w '%{http_code} ' "$u"; curl -sS --noproxy '*' "$u" | head -c 200; echo
done
```
常见情况：主卡桶悬空、NFT 卡桶也悬空（同一批资产迁移后未清理）。

### 5) 预判"接管后能做什么 / 不能做什么"（写报告口径）
- 能：控制分享预览卡片图（品牌 logo、活动文案、二维码），配合社交平台做仿冒入口
- 不能：在目标源内执行脚本、读 Cookie、调业务接口 —— S3 是站外第三方域，图片不执行脚本
  （除非返回 `image/svg+xml` 且下游在浏览器内联打开；分享卡片抓取器不渲染 SVG 脚本）
- 当前未接管时的现象：分享卡片裂图（本身也是资产治理缺陷，可单独低危报）

## 常见假阴性 / 误判
- **只打区域端点**：漏掉桶在别区时的 301，或漏掉全局已被占用
- **只看 HTTP 状态码**：把 `403 AccessDenied` 当成不存在；把 `404 NoSuchKey` 当成 `NoSuchBucket`
- **走代理未 `--noproxy '*'`**：拿到中间层 200/改写体，结论直接反了
- **点分桶名走 vhost 形态**（`<BUCKET>.s3.<REGION>.amazonaws.com`）报 TLS 证书不匹配 → 误判"域不存在"；
  这类桶只能 path-style 访问，引用方也正是这么写的
- **只抓首页**：og:image 常只在深链路由（/copy-trading/...、/welfare-hub/...）与特定语言下注入
- **抓的是缓存/预渲染快照**：加唯一 query 或换语言路由交叉确认
- **把"图片裂了"当成"桶不存在"**：必须走第 2/3 步二分

## 实测样例（只读，已脱敏）
```
GET https://www.<host>/zh/copy-trading/futures          → 200 / 136467B
  <meta name="twitter:image"  content="https://s3.ap-southeast-1.amazonaws.com/download.mega.vip/seors/card_new.jpeg"/>
  <meta property="og:image"   content="https://s3.ap-southeast-1.amazonaws.com/download.mega.vip/seors/card_new.jpeg"/>
同 URL 亦逐字出现在 /en/、/ko/ 同路由与 /zh/welfare-hub/home 的 live HTML

GET https://s3.ap-southeast-1.amazonaws.com/download.mega.vip/seors/card_new.jpeg
  → 404 NoSuchBucket  <BucketName>download.mega.vip</BucketName>
GET https://s3.ap-southeast-1.amazonaws.com/download.mega.vip/?location
  → 404 NoSuchBucket（无 301 / x-amz-bucket-region）
GET https://s3.amazonaws.com/download.mega.vip/
  → 404 NoSuchBucket（无 301 / x-amz-bucket-region）⇒ 全局未占用

第二分支：GET https://s3.ap-southeast-1.amazonaws.com/xt-prod-common-image-resized.mega.vip/common/xt-nft-dark.jpg
  → 404 NoSuchBucket  <BucketName>xt-prod-common-image-resized.mega.vip</BucketName>
```
构建产物对照（同一 SEO 组件逐字）：
```
getSocialImage(tenant):
  <tenant-alpha>            → /images/twitter-OG-card.png        （同源，正常）
  <beta/hathumb/wex/...>    → ""                                   （不下发）
  isFuture || category=futures → https://<OTHER_HOST>/common/Futures.png
  category=nft              → https://s3.ap-southeast-1.amazonaws.com/<BUCKET_B>/common/xt-nft-dark.jpg
  默认                       → https://s3.ap-southeast-1.amazonaws.com/<BUCKET_A>/seors/card_new.jpeg
```

## 证伪条件
- 任一 S3 端点返回 `200`（桶存在）、`301 PermanentRedirect` 携带 `x-amz-bucket-region`（桶在别区），
  或 `403 AccessDenied`（桶存在但私有）
- live HTML 的 `og:image` 已不再指向该 URL（改版/已修复）
任一成立，则"可被第三方认领"不成立。

## 修复建议
1. og:image / twitter:image 改用运营方自有受控 CDN 或主站同源静态资源，移除第三方 S3 裸引用
2. 若保留桶名：自行在对应 region 注册该桶，禁止匿名 PutObject，限制上传主体
3. 建立外链资产巡检：定期对生产 HTML/JS 中的 s3/oss/cos/r2/blob 直链批量探测
   `NoSuchBucket` / NXDOMAIN，发现悬空引用即修

## 同一打法、不同引用面
- 事务性邮件 body_html 内嵌 `<img>` 悬空桶 → 邮件品牌图注入：kb `dangling-s3-bucket-in-email-template-brand-image-injection`
- 官网下载页 `<a href>` 直链悬空桶 → 恶意 APK 投递：kb `dangling-s3-bucket-claim-supply-chain-apk`
- 本条目：SSR `<meta og:image>` / `<meta twitter:image>` → 社交分享卡片图替换