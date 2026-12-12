# Node SSR 站点根目录清单文件匿名可读 → 泄露服务端入口路径

## 前置条件
- 目标为 Node 系 SSR 站点（TanStack Start / Remix / Next 自定义 server / 裸 Express+SSR），静态资源与清单文件被放在**同一个 web 根**下。
- 零账号、零 Cookie、零 Token。
- 必须 `curl -sk --noproxy '*'` 直连；**经代理会被改写为 403**（本条最典型的假阴性）。
- 带桌面浏览器 UA，并补 `Origin` / `Referer: https://<目标域>`（部分 WAF 对裸 curl 请求头族更敏感）。

## 一、两发取清单（都应为 200 + application/json）
```bash
T='https://<target>'
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'

curl -sk --noproxy '*' -A "$UA" -H "Origin: $T" -H "Referer: $T/" \
     -w '\n[%{http_code} %{size_download}B %{content_type}]\n' "$T/package.json"
# → 200 / 53B / application/json
#   {"private": true,"main": "./server/index.mjs"}

curl -sk --noproxy '*' -A "$UA" -H "Origin: $T" \
     -w '\n[%{http_code} %{size_download}B %{content_type}]\n' "$T/package-lock.json"
# → 200 / 26B / application/json
#   {"lockfileVersion": 1}
```

## 二、必做阴性对照（证明不是 catch-all 兜底页）
该类站点普遍有 SPA/SSR 兜底路由，**任何路径都回 200 HTML**，所以「200」本身没有判别力。必须比对内容类型与长度：
```bash
curl -sk --noproxy '*' -A "$UA" -o /dev/null -w '%{http_code} %{size_download}B %{content_type}\n' "$T/zz-nonexist-<rand>"
# → 404 / 24452B / text/html; charset=utf-8     ← 兜底 404 壳（大 HTML）
curl -sk --noproxy '*' -A "$UA" -o /dev/null -w '%{http_code} %{size_download}B %{content_type}\n' "$T/server/index.mjs"
# → 404 / 24408B / text/html
```
判据：**`200 + application/json + 两位数字节` vs `404 + text/html + 两万字节`** —— 量级与类型双重差异，才是真实文件读取。
若 `package.json` 也回 404 HTML ⇒ 清单不在 web 根（常见于构建产物在 `dist/` 或 `public/` 子目录，可再试 `/public/package.json`、`/dist/package.json`、`/app/package.json`）。

## 三、拿到什么、能干什么
- `main: "./server/index.mjs"` ⇒ 服务端是 **Node ESM 单入口**，入口文件名与相对路径确定。
- `lockfileVersion: 1` ⇒ npm v5/v6 时代（老依赖树），可据此推断可用的 nday 区间。
- 有了精确入口路径，后续定向尝试（`/.env`、`/server/config.*`、`/server/index.mjs.map`、`/server/index.mjs`、构建日志）就不是盲猜。

## 四、影响边界（不夸大）
- 本样本 `package.json` 内容极简：**无 dependencies / scripts / version**，不含任何密钥。
- `/server/index.mjs` 本身返回 404 兜底页 ⇒ **未取得源码**；`/.env` 被 Cloudflare 边缘 403 拦截（`Attention Required!`）⇒ 无配置泄露。
- 价值定位：**暴露面坐标**（部署结构 + 入口文件名 + 依赖年代），不是直接凭据泄露。定级 low。

## 五、同轮阴性结论（避免重复劳动，同族前端可直接跳过）
- 74 个 client chunk 全量 grep：`service_role` / `SERVICE_ROLE` / `SUPABASE_SERVICE` / `RESEND` / `PAYSTACK` / `FLUTTERWAVE` / `FLW_` 均**无真实密钥命中**。
- 唯一 `sb_secret_` 命中是 supabase-js 库自身的格式校验字符串（`e.startsWith('sb_publishable_')||e.startsWith('sb_secret_')`）⇒ **误报**，别当泄露。
- sourcemap 面（8 路径 × `.js.map` / `.map` / `?v=` 变体）与 SSR 构建目录面（15 路径）直连复核全部 catch-all 404 或 9B `Not found`。
- 错误面仅回 `Seroval Error (step: 3)` 与 zod 业务提示，无栈帧（说明该站 NODE_ENV 已设生产，与 Express 默认错误页那条结论相反）。

## 六、修复
- 把 `package.json` / `package-lock.json` 排除在 web 根之外（构建产物只拷 `dist`/`public`，不要整仓部署）。
- 静态服务器加显式拒绝规则：`*.json` 中的清单类只允许 `manifest.json`/`asset-manifest.json`。
- 若必须保留，至少去掉 `main` 字段或改名为不可猜的构建元数据文件。

## 七、证据锚点
2026-11-13 02:30–02:40 UTC，ARTEX 执行机 Linux bash + curl 8.x，全程 `--noproxy '*'` 直连；输出文件 `F_7.bin`（package.json）/ `S_5.bin`（package-lock.json）/ `D_1.bin`（阴性对照）。