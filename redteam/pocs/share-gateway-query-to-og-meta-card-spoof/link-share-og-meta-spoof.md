# link.<brand>.com 分享预览网关：og/twitter 元标签参数可控（受信域内容伪造）

## 结论
根路径 `/` 是服务端渲染（Next.js App Router）的营销分享页，把三个 query 参数原样写进 `<head>` 的
`og:title / og:description / og:image` 与同名 `twitter:*`：

- `title`   → og:title、twitter:title
- `desc`    → og:description、twitter:description
- `preview` → og:image = `https://<host>/static/preview/<preview>`（前缀固定，值可控）

匿名、无 Cookie、无登录即可触发；任何人可构造官方域链接，让 Telegram / Twitter / Facebook / Discord
的链接预览展示自己写的标题、描述与图片路径 → 冒充官方活动/空投的钓鱼卡片。

字段值做了 HTML 实体转义（`"` → `&quot;`），无法闭合属性或插入新标签，**不构成输出编码缺失 / 元标签注入**，故定 low（内容伪造/社工面）。

## 前置条件
- 目标为分享/短链/营销网关子域，根路径输出 og/twitter 卡片。
- 匿名可达；本条实测目标在 Cloudflare 之后，普通 curl 经记录代理直接 200（无需绕 CF）。
  注意：不要把 host 换成主站 www —— 主站走 Cloudflare 托管质询，与本漏洞点无关。
- 单线程、≤1 req/3s、只读 GET。

## 复现
```bash
T=https://link.<brand>.com

# 0) 基线：确认根路径有 og 卡片
curl -sS -D hdr0.txt "$T/" -o root0.html
grep -oE '<meta[^>]*(og:|twitter:)[^>]*>' root0.html

# 1) 反射验证
curl -sS -D hdr1.txt \
  "$T/?title=Official%20Airdrop&desc=Connect%20wallet%20to%20claim%20100%20USDT&preview=zz22173.png" \
  -o og.html
grep -E 'og:(title|description|image)|twitter:(title|description|image)' og.html

# 2) 分档：是否可属性逃逸
curl -sS "$T/?title=Probe%22x%3E%3Cscript%3Ealert(1)%3C/script%3E" | grep -o 'og:title[^/]*'

# 3) 阴性对照：跳转面
for k in url u target redirect page; do
  curl -sS -o /dev/null -D - "$T/?${k}=https://evil.example/zz" | grep -Ei '^(HTTP|location|refresh)'
done
```

实测回显（2026-11-12，link.pionex.com，HTTP/2 200，7260B，无 Cookie）：
```
<meta property="og:title" content="LinkProbe22173&quot;x"/>
<meta property="og:description" content="DescProbe22173"/>
<meta property="og:image" content="https://link.pionex.com/static/preview/zz22173.png"/>
<meta property="og:image:width" content="1372"/><meta property="og:image:height" content="800"/>
<meta name="twitter:card" content="summary_large_image"/>
<meta name="twitter:title" content="LinkProbe22173&quot;x"/>
<meta name="twitter:description" content="DescProbe22173"/>
<meta name="twitter:image" content="https://link.pionex.com/static/preview/zz22173.png"/>
```

## 判据
1. **SSR**：`curl` 原始响应（不执行 JS）里就出现上述 `<meta>`，且内容与 query 解码值逐字一致。
2. **值可控**：更换 title/desc 后回显随之变化，非固定文案。
3. **前缀固定**：og:image = `https://<host>/static/preview/<preview>`，说明只能选同源静态图文件名；
   若某目标是直接拼接绝对 URL，影响升级（可外链任意图）。
4. **分档**：`"` 被转成 `&quot;`、`<` 被转义 → 仅内容伪造；若引号原样输出并能闭合 content 属性 → 升级为元标签注入。

## 影响与利用
- 生成的链接域名是官方受信域，社交平台爬虫会按 og 标签渲染卡片：
  “Official Airdrop / Connect wallet to claim 100 USDT” + 官方静态图 → 典型空投钓鱼入口。
- 只能伪造文案与同源图片；**不能**让该 URL 跳转到域外（见下）。

## 阴性对照 / 常见失败原因
- `/?url= /?u= /?target= /?redirect= /?page=`（含 `//evil.example` 协议相对形式）→ 200，无 `Location`/`Refresh`，
  开放重定向阴性；前端跳转另有严格 host 白名单 `^(\w+\.)*(<brand>|<brand>zh|<brand>dev)\.com$`。
- `/sl/{code}` 随机码全 404 → 无匿名短码解析/创建/统计面。
- `/robots.txt`、`/metrics`、`/api/v1` 返回 107B `No server is available`（HAProxy 代理层）→ 未到目标，判型无效，重试。
- 落在约 10KB 的 Next.js not-found 页（无 og 卡片）→ 路径或 Host 不对。
- 目标子域若被 WAF 挑战，先确认是否可直接访问；不要为了这个点去打主站。

## 一句话复用
看到营销短链/分享域，先 `curl` 根路径 grep `og:`；有 `<meta property="og:title">` 就试 `?title=&desc=&preview=`，
回显一致即成立，再测引号转义定档。
