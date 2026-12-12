# Next.js /_next/image 白名单 + CSP img-src 放行未注册 S3 桶：品牌域图片投毒/内容劫持

## 一、原理

Next.js 的 `/_next/image?url=...` 只按 `next.config.js` 的 `images.remotePatterns`（或 `domains`）判断“这个外部 URL 允不允许取”，**不关心该主机现在归谁**。同理，生产 `Content-Security-Policy: img-src` 把某些对象存储域列为受信来源后，浏览器也不再拦截。

如果这些域对应的 S3 桶名在 AWS 全局命名空间**没人注册**，任何人自建 AWS 账号即可注册同名桶（同区域），随后：

- 品牌域的 `https://<TARGET>/_next/image?url=https%3A%2F%2F<bucket>.s3.<region>.amazonaws.com%2F<key>&w=..&q=..` 会 200 回吐攻击者控制的图片，且响应来自品牌域（`Content-Type: image/*`，可被当作官方素材）；
- CSP `img-src` 直连分支也会正常渲染攻击者图片；
- 若页面/客户端仍引用该桶的固定对象键（OG 图、banner、line-url、币种 logo 等），即形成品牌内容劫持。

风险本质：**对被他人可认领的第三方资源授予信任**（悬空资源 + 信任边界错配），属配置逻辑缺陷；是否成“可利用”取决于现网是否还引用。

## 二、前置条件

1. 目标为 Next.js 站（响应头 `x-nextjs-*`，HTML 内有 `/_next/image?url=`），或无 optimizer 但 CSP img-src 放行了对象存储域（后者只有浏览器侧渲染面）。
2. 能拿到候选桶名：CSP 头、现网 chunk、`_app`、buildManifest、remoteEntry、APK 的 `libapp.so`、Wayback 归档旧构建、邮件模板。
3. 零凭据；不用登录。
4. 只读边界：**不注册桶、不写对象、不投递**（注册桶即改变第三方命名空间状态，通常超 RoE）。
5. 本机挂代理时必须 `curl --noproxy '*'`；域名被 ISP/出口拦截时走 CDN 分发域 + `Host` 头，或 `--resolve` 直连源站 IP。

## 三、取证四步（缺一步不成立）

### 1) 收集候选源（CSP + 构建产物）

```bash
T='https://<TARGET>'
curl -sS --noproxy '*' -D - -o /dev/null "$T/" | tr ';' '\n' | grep -iE 'content-security-policy|img-src'
# 抓 img-src 里所有对象存储域
curl -sS --noproxy '*' "$T/" | grep -oE 'https?://[a-z0-9._-]+\.(amazonaws\.com|aliyuncs\.com|r2\.dev|blob\.core\.windows\.net)' | sort -u
```

再从现网 chunk 捞一遍（真实使用面）：

```bash
# 先看 HTML 里引了哪些 chunk，再 grep 对象存储主机
curl -sS --noproxy '*' "$T/" | grep -oE '/_next/static/chunks/[^"]+\.js' | sort -u > chunks.txt
while read -r p; do curl -sS --noproxy '*' "$T$p"; done < chunks.txt \
  | grep -oE 'https?://[a-z0-9._-]+\.(amazonaws\.com|aliyuncs\.com|r2\.dev)' | sort | uniq -c | sort -rn
```

判据：**出现次数 > 0 的候选**才可能是活跃引用；只在 CSP 里出现、chunk 里 0 引用的是“信任面存在但未用”，只能定条件性风险。

### 2) 探 optimizer 主机白名单（阳性/阴性/上游三向对照）

```bash
T='https://<TARGET>'
U='https%3A%2F%2F<BUCKET>.s3.<REGION>.amazonaws.com%2Fprobe.png'

# A. 目标桶（重点看 http_code 与 body 长度/文案）
curl -sS --noproxy '*' -o /tmp/a.txt -w 'A %{http_code} %{size_download}\n' \
  "$T/_next/image?url=$U&w=64&q=75"; cat /tmp/a.txt; echo

# B. 阴性对照：同桶名的别的区域 + 随机桶名
curl -sS --noproxy '*' -o /dev/null -w 'B1 %{http_code} %{size_download}\n' \
  "$T/_next/image?url=https%3A%2F%2F<BUCKET>.s3.<OTHER_REGION>.amazonaws.com%2Fprobe.png&w=64&q=75"
curl -sS --noproxy '*' -o /dev/null -w 'B2 %{http_code} %{size_download}\n' \
  "$T/_next/image?url=https%3A%2F%2Fzz$(date +%s).s3.<REGION>.amazonaws.com%2Fprobe.png&w=64&q=75"

# C. 上游可达性对照（同白名单域、非图片键）
curl -sS --noproxy '*' -o /dev/null -w 'C %{http_code} %{size_download}\n' \
  "$T/_next/image?url=https%3A%2F%2F<KNOWN_WHITELISTED_HOST>%2Findex.html&w=64&q=75"
```

### 3) 判桶名是否无人注册

```bash
for h in '<BUCKET>' ; do
  echo "== $h"
  curl -sS --noproxy '*' -D - -o /tmp/b.xml "https://$h.s3.amazonaws.com/" | head -20
  cat /tmp/b.xml | head -c 300; echo
  # 区域端点 + List 探测（只读）
  curl -sS --noproxy '*' -o /dev/null -w 'regional %{http_code}\n' \
    "https://$h.s3.<REGION>.amazonaws.com/?list-type=2&max-keys=1"
done
```

判据：`404` + `<Code>NoSuchBucket</Code>` + **无** `301`/`x-amz-bucket-region` = 桶名在全局命名空间未被占用（可被第三方注册）。
若返回 `403 AccessDenied` 或 `200`，说明已被占用，链条不成立（但可能另有“可匿名读”类问题，见 KB#7051）。

### 4) 判定现网消费面

```bash
# 全量静态产物里找引用
grep -rilE '<bucket1>|<bucket2>' ./dist ./_next ./assets 2>/dev/null | wc -l
# 归档/旧客户端（证明历史使用，不证明当前可利用）
# Wayback: grep -oE 'getSocialImage.{0,400}' <archived _app-*.js>
# APK: strings lib/*/libapp.so | grep -E '<bucket>|line/line-url'
```

## 四、判据表

| 现象 | 含义 |
|---|---|
| `200` + `image/*` | 上游 2xx 且为图片；若桶本应无人注册，说明已被占用/有人放了对象 → 重新核对 |
| `404` / ~57B `"url" parameter is valid but upstream response is invalid` | **白名单通过**，但上游非 2xx（NoSuchBucket 的 404 被逐字透传）→ 命中主证 |
| `500` | 不在白名单以外的失败：DNS 解析失败 / 拒连 / TLS 失败 |
| `400` / ~30B `"url" parameter is not allowed` | 不在 remotePatterns 白名单（换桶名/换区域再试） |
| `400` / ~43B `"url" parameter is not a valid image` | 白名单通过但 Content-Type 非图片（如 index.html），可作“上游可达”的正对照 |
| S3 直连 `404 NoSuchBucket` + 无 `301`/`x-amz-bucket-region` | 桶名未被注册，可被认领 |
| S3 直连 `403 AccessDenied` | 桶已存在且拒绝匿名 → 不是悬空桶 |
| CSP img-src 含该域，但 chunk 引用数 0 | 信任面存在、现网未用 → 只能报条件性风险（medium/low） |

## 五、失败时的常见原因

- **拿到 400 `not allowed`**：桶名对了但区域写错（`remotePatterns` 的 hostname/port/pathname 是精确匹配的，`ap-southeast-1` 与 `ap-east-1` 是两个不同条目）。
- **拿到 200 HTML/SPA**：上游是静态托管的 SPA 回落，不是图片，不要当“桶可控”。
- **代理污染**：系统代理/TUN 会按 Host 分流或返回缓存页 → 全 200 或全 000 的假结论；必须 `--noproxy '*'`，必要时 `--resolve` 直连源站 IP 复核。
- **域名被封**：直接打 `www.<brand>` 可能超时/重置，改 CDN 分发域 + `Host` 头（同一 CloudFront 行为）。
- **把“历史构建里出现过”当成“现网可利用”**：必须做现网 chunk/_app/buildManifest/remoteEntry 的全量 grep，引用为 0 就只能定条件性风险。
- **桶名可能被他人抢注**：验完到报告前有窗口期；报告里要写明“验证时点未被占用”。

## 六、影响与边界

- 成立（现网仍引用）：品牌域下官方 URL 回吐攻击者图片 → 图片投毒、钓鱼素材、行情/币种图标替换、品牌内容劫持；CSP 直连分支同步失效。
- 仅历史引用/仅 CSP 放行：条件性风险，medium 及以下，需第三方先注册桶才成立。
- 升级可能（需独立核实目标 Next.js 版本）：图片优化器本身的历史问题（如任意文件名/内容下载类 CVE）若存在，可把“仅图片”扩展为“任意内容回吐”；**不要在没有版本证据时写进结论**。
- 不构成：SSRF/内网访问（该面只取外部 HTTPS 图片）、凭据泄露、直接写权限。

## 七、本次实测参数（复核用）

- 目标：`https://www.mgbx.com`（源站 `--resolve` 23.147.76.2/3/4，`-k`）
- 未注册桶：`dgakk.s3.ap-southeast-1.amazonaws.com`、`hashex-1.s3.ap-southeast-1.amazonaws.com`（CSP img-src 另列 `hhex-1.s3.ap-southeast-1`）
- 白名单命中：两者均 `404 / 57B`；`ap-east-1` 变体与随机桶 `400 / 30B not allowed`；`hash-1/index.html` `400 / 43B not a valid image`
- 桶状态：`https://dgakk.s3.amazonaws.com/`、`https://hashex-1.s3.amazonaws.com/` → `404 NoSuchBucket`，无 301/region 头
- 消费面：Wayback 2026-06-11 归档 `_app` 的 `getSocialImage:"demo"` → `dgakk.../banner/2024112708493398134000086.jpg`；`com.mgbx.io` 1.3.9 `libapp.so` 含 `hashex-1/line/line-url`（1.6.5 已移除）；现网构建（228 chunk + `_app` + buildManifest + remoteEntry）引用 0 → 条件性
- 时间：2026-11-18 14:36–14:52 UTC；全程只读，未注册桶/未写对象/未投递