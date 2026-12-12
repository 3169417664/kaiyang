# SSR 反射 XSS 判据矩阵（Next.js pages-router）

## 测试标记
marker = cg13u + 变体：
- `%3C%2Fscript%3E%3Cscript%3Ealert(1)%3C%2Fscript%3E`
- `%3C%21--` / `--%3E`
- `%22%3E%3Cimg%20src%3Dx%20onerror%3Dalert(1)%3E`
- `%27%3E%3Csvg%20onload%3Dalert(1)%3E`
- `%253C%253Eb`（双编码，验是否二次解码）
- `%0d%0aX-Inj%3A%20yes` / `%250d%250aX-Inj%3A%20yes`

## 判定
1. 抓原始 HTML（curl -D 头 + 落盘 body），用 HTML 解析器（convert_charrefs=False）分类：
   - attr(link/meta/a) → 期望 percent 编码
   - text(title/a/h1/div) → 期望 HTML 实体
   - script 文本（只有 __NEXT_DATA__）→ 期望 \u003c JSON 转义
2. 若出现裸 `<` 于 script 文本或未加引号属性 → 做浏览器/DOM 复核。
3. JSON-LD 单独确认（很多站根本没有）。
4. 404/500 页单独打标记（常直接丢参，不能把“无命中”当“已转义”）。

## nginx 解码回填 Location 的边界
- 观测：/pro/ex/%3Cb%3E → 302 `Location: /exchanges/<b>`；/stocks/<x>、/currencies/<x> → 301 大写回填；正文 text/plain 回显同串。
- CRLF：%0d%0a 单次解码后 → 500（Next 错误页，无 Location）；%250d%250a → Location 字面 %0d%0a。
- 结论：无输出编码 ≠ 可利用；需浏览器 URL 规范化 + 固定前缀双重约束，只有“下游把 Location 直出 HTML”时才升级。