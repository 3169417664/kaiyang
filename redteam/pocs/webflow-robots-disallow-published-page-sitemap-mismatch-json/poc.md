# Webflow 站点：robots.txt Disallow 的页面其实公网可访问 + 被 sitemap 收录

## 结论一句话

Webflow 的 `robots.txt Disallow` 只是「不要索引」，**不是访问控制**。运营常把草稿/测试页用 Disallow「藏起来」，
结果页面本身仍是 published 状态 → 200 公开返回，还被公开 `sitemap.xml` 收录，形成自相矛盾的配置。
另外 Webflow 已发布页在 URL 后加 `.json` 可无鉴权取到该页设计数据。

## 前置条件

- 目标为 Webflow 托管的营销站（HTML 含 `data-wf-site` / `data-wf-page`、`/js/webflow.<hash>.js`）。
- 前置可能有 Cloudflare / openresty（POST 打到静态层返回 405 是重要判据）。
- 零凭据；普通浏览器 UA 即可。
- 本机有系统代理 / fake-ip 时必须 `--noproxy '*'`（python 用 `requests(trust_env=False)`），
  否则会拿到代理页，造成假 200 / 假 403 —— 这是本类最常见的误报来源。

## 1) 取「被隐藏」路径清单

```bash
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0 Safari/537.36'
curl -sS --noproxy '*' -A "$UA" "https://<TARGET>/robots.txt"
# Webflow 站点常见写法（绝对 URL）：
#   Disallow: https://<TARGET>/draft-form
#   Disallow: https://<TARGET>/qr-link
#   Disallow: https://<TARGET>/apple-pay
```

## 2) 逐条验证是否真 200

```bash
for p in draft-form qr-link apple-pay test untitled; do
  curl -sS --noproxy '*' -A "$UA" -o /tmp/o.html \
       -w "%{http_code} %{size_download} /$p\n" "https://<TARGET>/$p"
  grep -o '<title>[^<]*' /tmp/o.html | head -1
done
```

判据（必须同时看）：
- `200`
- 体积是正常页面量级（几十 ~ 几百 KB，不是 0 也不是几百字节的错误页）
- `title` 是表单/页面名（如 `form`、某个内部命名）

然后看 HTML 里的表单与占位文案，判断是不是草稿/测试产物：

```bash
grep -oE '<form[^>]*id="[^"]+"' tmpl.html
grep -oE 'name="[^"]+"' tmpl.html | sort -u
grep -oE 'Pensado para vos[^<]*' tmpl.html
```

典型信号：收集姓名 / 邮箱 / 电话 / CUIT（证件号）/ 就业状况 的表单，却带 `xx` 之类占位文本。

## 3) 与 sitemap 交叉验证「配置矛盾」

```bash
curl -sS --noproxy '*' "https://<TARGET>/sitemap.xml" | grep -oE '<loc>[^<]+' 
```

判据：同一批路径**同时**出现在 robots 的 Disallow 里和 sitemap 的 `<loc>` 里。
这说明它们是「已发布但禁止索引」，不是「未发布」，因此不是安全隔离，只是配置不一致。

## 4) 已发布页 `<slug>.json` → 无鉴权页面数据

```bash
curl -sS --noproxy '*' -D - --compressed -o page.json "https://<TARGET>/<published-slug>.json"
python3 -c '
import json;d=json.load(open("page.json"))
p=d.get("page",{})
print("page._id", p.get("_id"))
print("symbols", len(d.get("symbols",[])), "domNodes", len(d.get("domNodes",[])))
print("ix3Interactions", bool(d.get("ix3Interactions")))
'
```

判据：`200` + `Content-Type: application/json`，body 含 `page._id` / `symbols[]` / `domNodes` / `ix3Interactions`。
对照实验：**未发布（unpublished）slug 的 `.json` 仍返回 404** —— 用它排除「这是 SPA 兜底假 200」。
内容通常是设计/结构数据，未必含凭据，但能还原页面上未展示的区块、文案与跳转。

```bash
curl -sS --noproxy '*' -o /dev/null -w '%{http_code}\n' "https://<TARGET>/<random-slug>.json"   # 期望 404
```

## 5) 危害界定（必做，防止高报）

```bash
curl -sS --noproxy '*' -o /dev/null -w '%{http_code}\n' -X POST \
  -H 'Content-Type: application/x-www-form-urlencoded' \
  --data 'name=test&email=test@example.com&Telefono=123' \
  "https://<TARGET>/<form-slug>"
```

- 看到 `405 Not Allowed`（openresty/Webflow 静态层）→ 域名侧不处理提交，**不能证明攻击者可回收数据**，
  危害限于「内部/测试页面暴露 + 可拿真实品牌 URL 做社工钓鱼 + 表单字段暴露业务设计」→ 定 `low`。
- 只有在页面自带后端 action（第三方表单服务）且能证明数据落到可控接收端时，才上调等级。

## 失败常见原因

| 现象 | 原因 |
|---|---|
| 403 / 换页 / 体积异常小 | 走了系统代理或 fake-ip，拿到代理页；必须 `--noproxy '*'` |
| 403 带 CF/挑战特征 | Cloudflare Managed Challenge；换真实浏览器 UA，或 curl_cffi `impersonate="chrome131"`、放慢到 ≥1–2s/请求 |
| `.json` 404 | 该 slug 未发布/已删；只有真正 published 的页面才有 |
| sitemap 里没有 | sitemap 可能是手写静态文件，滞后于实际发布；以页面 200 为准 |
| POST 返回 200 但无意义 | 前端 JS 提交到第三方表单服务，需在浏览器网络面板确认实际 action |

## 修复建议（写报告用）

- 真正不需要的草稿/测试页应在 Webflow 后台 **unpublish**，而不是只加 robots Disallow。
- 从 sitemap 中移除内部页面；sitemap 应只含面向公众的落地页。
- 已发布但确需私有的页面，应在边缘（Cloudflare Access / Basic Auth）加访问控制。