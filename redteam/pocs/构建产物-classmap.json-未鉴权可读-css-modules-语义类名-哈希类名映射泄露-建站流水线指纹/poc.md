# 构建产物 classmap.json 未鉴权可读：CSS Modules 类名映射 + 建站流水线指纹

## 一、适用与前置

- 目标：静态 SEO/导流站，前端使用 SCSS + CSS Modules（HTML class 形如 `_af5oeqkv`、`_iobwlpa7`）。
- 零账号 / 零 Cookie / 零 Token，纯只读 GET。
- 必须 `curl --noproxy '*'` 直连：平台 mitmproxy 对这类站点常 TLS 握手失败，走代理会得到全阴性假结论。
- 串行 ≥1s，桌面 Chrome UA。

## 二、复现步骤

```bash
H='https://<target>'
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'

# 1) 主判据：直接取构建产物
curl -sS --noproxy '*' -A "$UA" -o cm.json -D cm.hdr \
  -w '%{http_code}|%{size_download}|%{content_type}\n' "$H/classmap.json"
# 期望：200|application/json

# 2) 用 ETag 低 16 位十六进制与字节数互校（排除软 404 / WAF 伪造 200）
#    etag: "478-xxxx" → 0x478 = 1144 = size_download ⇒ 真实文件

# 3) 解析内容：顶层应为「语义类名 → 哈希类名」扁平映射
python3 - <<'PY'
import json
d = json.load(open('cm.json'))
print('entries:', len(d))
print(list(d.items())[:5])
PY
# 命中形态：{"fixed":"_j1hjcz28","logo":"_4go0nv1n","regular":"_mn1lfmxy",
#           "faq__question":"_af5oeqkv","login_button":"_iobwlpa7", ...}

# 4) 与主 CSS 交叉验证（同一构建流水线）
curl -sS --noproxy '*' -A "$UA" "$H/styles/main.css" -o main.css
head -1 main.css
# 期望形如：/* template-01 base styles (SCSS) */
# 再统计 classmap 的哈希类名在 main.css 与各 HTML class 属性中的命中率

# 5) 阴性对照：确认不是静态站统一兜底
for p in /.classmap.json /assets/classmap.json /blocks/classmap.json /pages/classmap.json \
         /build/classmap.json /dist/classmap.json /styles/main.css.map /scripts/main.js.map \
         /styles/main.scss /package.json; do
  printf '%-28s ' "$p"
  curl -sS --noproxy '*' -A "$UA" -o /dev/null -w '%{http_code} %{size_download}\n' "$H$p"
done
# 期望全部 404（同体积默认页）
```

## 三、判据

成立需同时满足：

1. `/classmap.json` 返回 `200 + application/json`，且响应体可被 JSON 解析为 40+ 组 `语义名→_hash类名` 映射；
2. ETag 的十六进制长度前缀与 `size_download` 一致（或 `last-modified`/`etag` 表明是真实静态文件），排除软 404；
3. classmap 中的哈希类名在站点 HTML 的 `class` 属性与 `styles/main.css` 中大量出现（交叉命中率高）；
4. `styles/main.css` 首行模板注释（如 `/* template-01 base styles (SCSS) */`）与 classmap 同源，构成建站流水线指纹；
5. 同类候选路径（`.classmap.json`、`assets/`、`dist/`、`build/`、`pages/`、`blocks/`、`*.map`、`package.json`）全部 404，证明是 webroot 真实部署而非站点兜底。

## 四、影响口径（勿夸大）

- 泄露内部组件命名体系与页面结构语义（FAQ、登录按钮、导航、区块名等），可用于快速还原页面模块清单、辅助前端逆向与后续测试定位；
- `/classmap.json` + `styles/main.css` 的 `template-01` 注释可作为**同一建站系统/流水线的可复用指纹**，用于在其他站点反查同源资产；
- 仅信息泄露（low），**不直接导致权限提升、不构成账号接管或资金链路**。除非同站另有 `.map`/源码包/硬编码密钥，才另行定级。

## 五、失败/假阴性常见原因

| 现象 | 原因与处理 |
|---|---|
| 000 / TLS EOF / 全路径无响应 | 走了 mitm/企业代理；必须 `--noproxy '*'` 直连 |
| 所有路径都 200 且字节相近 | 站点 SPA 兜底；必须做 JSON 解析 + ETag/size 互校 + 404 对照 |
| `/classmap.json` 401/403 | 可能被 CDN/WAF 规则挡；带随机 cache-buster 复核，并确认不是路径级策略 |
| 类名对不上 | 哈希类名随构建轮换；换站点/换构建要重新现取，勿抄死值 |
| 只有 classmap 没有 main.css 模板注释 | 仍可判信息泄露，但流水线指纹需另找构建特征（资源戳、bundle 命名规范等） |