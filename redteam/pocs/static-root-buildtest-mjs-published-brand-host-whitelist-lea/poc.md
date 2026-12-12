# 静态站根目录误发布构建期 Node 脚本 → 品牌域白名单泄露

## 0. 前提与适用面

- 目标为**静态生成站**（Astro/Eleventy/自研 build.mjs → 产出 HTML），Web 服务器把
  **仓库根目录**直接当站点根发布（本例 Caddy `file_server`，无 rewrite 白名单）。
- 零凭据、公网直连即可，不需要任何账号。
- 必须 `curl --noproxy '*'`：平台/本机代理会改写或截断响应体，是最大假阴性来源。
- 带桌面 UA，部分边缘会拒绝空 UA。

本条目不是"整仓库源码泄露"（已用对照组排除），价值在**白标域清单**与**构建事实**。

## 1. 打点：猜构建期文件名

静态站根目录常见误发布文件（按命中率排序）：

```
/<name>.test.mjs          # node:test 用例，构建时用来校验产物
/<name>.mjs               # 上面 test 文件 import 的源模块（往往一起上线）
/build.mjs  /build.js     # 构建脚本
/package.json /package-lock.json
/README.md  /.env  /Dockerfile  /compose.yml
/sitemap.test.mjs  /home.test.mjs
```

`<name>` 从站点自身的产物名/导航/sitemap 里取（本例 `marketing-attribution`、
`knowledge-center`、`sitemap`、`home`）。

## 2. 主判据（三条同时成立）

```bash
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36'
H=https://<TARGET_HOST>

curl -sS --noproxy '*' -m 20 -A "$UA" \
  -o ma.test.mjs -w '[%{http_code} %{size_download}B %{content_type}]\n' \
  "$H/marketing-attribution.test.mjs"
```

命中判据：

1. `200`；
2. `content-type: text/javascript`（不是 `text/html` 的 SPA 兜底页）；
3. 正文含 `import test from "node:test"` / `node:assert/strict`。

实战回显（示例值，换目标会变）：

```
[200 22184B text/javascript; charset=utf-8]
```

体积量级：单文件 10–25KB 属正常，明显小于 1KB 的多半是兜底页。

## 3. 提情报（真正值钱的两块）

### 3.1 品牌域白名单

```bash
grep -oE 'https?://[A-Za-z0-9._:/-]+' ma.test.mjs | sort -u
grep -nE 'BRAND_ROOT_HOSTS|FIRST_PARTY_ROOT_HOSTS|HOSTS *=|allow|whitelist' *.mjs
```

实测拿到的常量形态（生产源模块里是数组常量，比测试文件里散落的 URL 更干净）：

```js
const BRAND_ROOT_HOSTS = [
  "chatgpt360.pro", "chatgqt.plus", "claude360.pro",
  "gemini360.pro", "grok360.pro", "chatgqt.pro",
];
const FIRST_PARTY_ROOT_HOSTS = [
  "yinlujing.com", "ailighthousehub.com",
  ...BRAND_ROOT_HOSTS,
  "yinlujing.net", "aiyh.store",
];
```

配合同站自身的子域（`agent-a.<brand>` 等）即可推出完整白标矩阵。
**这一步替代了对目录的凭据强度验证**：不用爆破就能拿到同一运营方的全部品牌域。

### 3.2 构建流水线与内容源清单

`*.test.mjs` 常自带构建期常量与源数据：

```js
const ROOT = path.dirname(fileURLToPath(import.meta.url));
const PUBLISHED_AT = "2026-07-25";
const articles = [
  { slug: "ai-model-task-selection", title: "..." },
  ...
];
```

可读出：静态站由 Node 脚本生成、发布日期、未上线条目的 slug/title、
HTML 抽取与断言逻辑（即"站点内容是怎么被校验的"）。

### 3.3 顺藤摸瓜取生产源模块

测试文件头部就是索引：

```js
import { appendMarketingAttribution, decorateBrandLinks,
         resolveLandingSessionAttribution } from "./marketing-attribution.mjs";
```

直接把 `./xxx.mjs` 拼到根上取回，往往能拿到**未混淆的生产逻辑全文**
（本例 14093B，含完整归因参数表、长度上限、时间窗、放行条件）：

```bash
curl -sS --noproxy '*' -A "$UA" -o ma.mjs -w '[%{http_code} %{size_download}B]\n' \
  "$H/marketing-attribution.mjs"
grep -nE 'export (const|function)|MAX_|_MS *=|protocol|port|username' ma.mjs
```

本例生产逻辑里的放行规则（对后续构造链接很有用）：

- 目标必须是 `https:`；
- `port` 必须为空（**带 :8443 一律不放行**）；
- `username` / `password` 必须为空（禁 userinfo）；
- `hostname` 必须命中 `BRAND_ROOT_HOSTS`（含子域 `endsWith("." + root)`）；
- 营销参数按 key 白名单清洗（长度上限 256 / click-id 512），超长截断。

## 4. 对照组（必做，决定定级）

```bash
for p in /build.mjs /package-lock.json /README.md /.env /Dockerfile /compose.yml /knowledge-center.mjs; do
  printf '%-26s ' "$p"
  curl -sS --noproxy '*' -m 20 -A "$UA" -o /dev/null -w '%{http_code} %{size_download}B\n' "$H$p"
done
```

判读：

- 只有 `*.test.mjs` + 被 import 的 `.mjs` 是 200，其余 404/0B
  ⇒ **构建期测试文件误发布**，定级 low（信息泄露，无凭据）。
- 若 `/.env`、`/package-lock.json`、`/build.mjs` 也 200
  ⇒ 整仓库（含发布流水线）泄露，定级上调，并立刻查 `.env` 内凭据。

归一化回显（本例实测）：

```
/marketing-attribution.test.mjs   200 22184B text/javascript; charset=utf-8
/knowledge-center.test.mjs        200 13724B text/javascript; charset=utf-8
/marketing-attribution.mjs        200 14093B text/javascript; charset=utf-8
/build.mjs                        404 0B
/.env                             404 0B
/package-lock.json                404 0B
/knowledge-center.mjs             404 0B
```

## 5. 失败/假阴性常见原因

| 现象 | 原因 |
|---|---|
| 全部 `000` / TLS EOF | 走了代理（本机或平台 mitm），未加 `--noproxy '*'` |
| `200` 但 body 是 HTML 应用壳 | 目标有 SPA 兜底，200 不代表文件存在——必须校 `content-type` 与正文 |
| `403` | 边缘/WAF 拦无 UA 或非常规 UA，补桌面 UA 重试 |
| `404` 且 0B | 该文件确实未发布；换 `<name>` 再试，或目标已重新构建清理 |
| 大小写/尾斜杠差异 | `/x.test.mjs/` 会 404，保持原样路径 |

## 6. 为什么值得入库

- 这是**成本极低、信噪比极高**的一类情报：一发 GET 换一份完整白标域清单，
  比对该运营方逐目录猜解便宜几个数量级。
- 得到的域清单可直接喂给后续任务做同源扩线（同模板站往往共享后台、
  支付通道与用户库），也是判断"多个站是否同一运营方"的硬证据。
- 生产 `.mjs` 全文可读时，前端侧归因/放行/参数清洗逻辑等价于白盒。

## 7. 处置建议（给防守方）

构建产物目录与仓库根目录物理隔离；发布前 `rm -f **/*.test.mjs` 并在 CI 里加
"产物中不得出现 .mjs/.map/测试文件"的断言；Caddy 侧对 `*.mjs` `*.test.*`
显式 `respond 404`。