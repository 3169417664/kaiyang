# Vite 根路径构建清单 /.vite/manifest.json 未授权读取 → 依赖栈与模块边界全量泄露

## 适用场景 / 前置
- 站点为 Vite 构建的 SPA（React / Vue 皆可），构建时未关闭 manifest。
- **Vite 默认输出目录是 `dist/.vite/manifest.json`**；很多部署直接把 `dist/` 整个丢到 webroot，
  于是对外路径变成 **`/.vite/manifest.json`**（不是 `/build/manifest.json`，也不是 `/manifest.json`）。
- 静态层（nginx / Cloudflare / Vercel / 对象存储）没把 `.vite/` 或 `.json` 剔掉。
- 零凭据：不需要 Cookie / Token / CSRF。

## 核心难点：SPA 软404（soft 404 / catch-all fallback）
SPA 前置常把任意不存在路径 rewrite 到 `index.html` 并返回 **HTTP 200 + text/html**。
所以「200 就是存在」在这里完全不成立，必须三元判别：

| 判据 | 软404（假阳性） | 真清单（成立） |
|---|---|---|
| `content-type` | `text/html; charset=utf-8` | `application/json; charset=utf-8` |
| `content-length` | = 站点 index.html 大小（本例 23935B） | 显著不同且小（本例 2024B） |
| `content-disposition` | `inline; filename="index.html"` | `inline; filename="manifest.json"` |
| 体可 JSON 解析 | 否（是 HTML） | 是，对象且条目 >3 |

### 第 0 步：立基线（不可省）
```bash
T=https://<TARGET_HOST>; UA='Mozilla/5.0 ... Chrome/126.0 Safari/537.36'
curl -sS --noproxy '*' -m 20 -A "$UA" -D base.h -o base.b "$T/zz-nonexist-probe-$RANDOM.html"
grep -iE '^(HTTP/|content-type|content-length|content-disposition)' base.h
```
拿到 `L_base`（index.html 长度）、`CT_base`（text/html）、`CD_base`（filename="index.html"）。

### 第 1 步：打清单
```bash
curl -sS --noproxy '*' -m 20 -A "$UA" -D mf.h -o mf.json "$T/.vite/manifest.json"
grep -iE '^(HTTP/|content-type|content-length|content-disposition)' mf.h
python3 -c 'import json;d=json.load(open("mf.json"));print(len(d),"entries");[print(k,"->",v.get("file"),"dyn=",v.get("isDynamicEntry",False)) for k,v in list(d.items())[:15]]'
```

## 清单长什么样（本例实测）
```json
{
  "_client-DPTfiMMj.js": {"file":"assets/client-DPTfiMMj.js","name":"client","isDynamicEntry":true},
  "index.html":          {"file":"assets/app-9SzGX6P6.js","name":"app","isEntry":true,"css":["assets/app-BQqmT_4n.css"]},
  "node_modules/canvg/lib/index.es.js":                    {...},
  "node_modules/html2canvas/dist/html2canvas.esm.js":      {...},
  "node_modules/dompurify/dist/purify.es.mjs":             {...},
  "node_modules/react-quill-new/lib/index.js":             {...}
}
```
两类 key 的价值不同：
- `index.html` / `src/...` / `resources/js/...` → **入口与功能模块地图**（哪个 chunk 是登录、后台、支付、上传）。
- `node_modules/<pkg>/dist/...` → **依赖栈指纹**（本例可断定用了 html2canvas + dompurify + canvg + react-quill：
  截图/清洗/Canvas/富文本，常见于「结果分享卡片」「导出图片」这类功能，可作为业务面推断与已知 CVE 排序依据）。

## 判据（三条同时满足）
1. HTTP 200 且 `content-type` 是 `application/json`（不是 `text/html`）；
2. `content-length` ≠ 基线 `L_base`，`content-disposition` 的 filename 是 `manifest.json`；
3. 体可 `json.loads` 成功、是对象、条目数 > 3，key 为源码/包路径，value 含 `file: assets/xxx-<hash>.js`。

## 按清单取 bundle
`file` 字段通常相对站点根（本例就是 `/assets/...`）。候选前缀按第 1 步的响应目录反推：
```bash
for p in "/$f" "/assets/$(basename $f)" "/.vite/$f"; do ... done
```

## 阴性对照怎么写（本例的关键手法）
目标对 `/assets/*.map` 整段返回 **403 + content-length: 1 + text/plain**（Cloudflare/Vercel 规则）。
因此「`.map` 拿不到」不能推出「清单拿不到、200 是假的」。正确做法：
- 用**同类路径的不存在名**（`/assets/zzz-nonexist-xyz.js.map`）与实际存在的 `.map` 各打一发，
  两者返回**逐字节相同** → 证明是规则拒绝，不是文件不存在；
- 再用上面的三元判别确认清单确实是 200 + JSON，二者互不干扰。

## 定级与后续
- 单独这一条 = **低危 info-expose**：不含密钥/token/接口凭据，不直接造成数据泄露。
- 但它是白盒化的入口：
  1. 按 chunk 名定位后台/管理/上传/支付模块 → 逐个做鉴权（BFLA）测试；
  2. `isDynamicEntry` + `imports` 给出路由懒加载树，等价于前端路由表；
  3. `node_modules` 指纹 → 已知前端库 CVE 排序（如旧版 DOMPurify 的 mXSS）。
- 报告口径：写「部署产物清单非预期暴露，泄露完整前端模块结构与依赖栈，可用于后续攻击面测绘」，
  不要写成数据泄露或权限问题。

## 相关条目
- `/build/manifest.json`（Laravel/Livewire 风格、`resources/js` 源码路径、含 Livewire 方法还原）：
  见 `vite-manifest-json-unauth-build-manifest-entry-leak`。同技术、不同发布布局，路径候选表两处都要带上。

## 失败常见原因
| 现象 | 原因 / 处理 |
|---|---|
| 200 但体是 `<!doctype html>`、长度 = L_base | SPA 软404；按三元判别否掉，别当命中 |
| 404 | 未开 manifest 或布局不同；依次试 `/.vite/manifest.json`、`/manifest.json`、`/build/manifest.json`、`/dist/.vite/manifest.json`、`/public/build/manifest.json`、`/.vite/manifest-assets.json` |
| 403 / 连接重置 | CDN/WAF；补全浏览器头或换 TLS 指纹（curl_cffi impersonate=chrome） |
| 走代理拿到非目标页 | 必须 `--noproxy '*'` 直连 |
| 清单条目 file 抓 404 | 前缀猜错；从入口 HTML 的 `<script type="module" src>` 反推真实前缀 |