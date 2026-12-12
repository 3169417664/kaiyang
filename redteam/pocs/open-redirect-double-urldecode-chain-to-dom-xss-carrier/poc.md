# 开放重定向链到站内 DOM XSS 落地页：双重 urldecode 的编码层级判定

## 适用条件
- 开放重定向端点把 `uri` 参数写入 302 Location，且框架在 `$_GET` 解码之外又做了一次 `urldecode`（ThinkPHP 常见）。
- 想链到一个「需要用百分号编码承载 HTML 实体」的站内 XSS 落地页（如 mkdocs-material `?q=` 的 `del.innerHTML` 注入）。

## 判据：先定解码次数，再定编码层级
用三级编码分别试投，看浏览器最终 URL：
- E1（对目标 URL 编码 1 次）：Location 被多解一层 → 目标页收到的 `&#32;` 变成 `#`，`#` 后全成 fragment，q 被截断（实测 0 个 iframe）。
- E2（编码 2 次）：Location == 目标 URL 原样（保留 `%26%2332%3B`），目标页正常解出 `&#32;` 实体 → 注入成功。
- E3（编码 3 次）：Location 变成 `https%3A%2F%2F...` 非合法 URL，动作回落站内首页（如 www.mathwallet.org/en-us/）。

## 命令骨架（Python）
```python
E = lambda s: urllib.parse.quote(s, safe="")
doc_url = "https://doc.example.org/?q=" + E(payload)
chain = "https://s1.example.org/index.php/site/redirect/x.php?uri=" + E(E(doc_url))  # E2
```
浏览器（Playwright/Chromium）打开 chain，断言最终 URL == doc_url 且 `document.querySelectorAll('iframe').length > 0`。

## 坑
- 实体里的 `#` 是 fragment 分隔符：只要 Location 中还原成字面 `#`，查询串即被截断——这是判断"多解一层"的最快信号。
- 0 宽 0 高 iframe 用 `position:fixed;width:0;height:0;left:-1000px;border:0`，移除前后比较 `documentElement.scrollHeight` 证明无布局位移。
- `data:` / `javascript:` 在 Chrome 中经 302 落地会被拦（`ERR_UNSAFE_REDIRECT` / `ERR_ABORTED`），只能当服务端/非浏览器客户端层面的伪协议证据；浏览器链必须用 http(s) 承载页。

## 实测
2026-11-10 mathwallet.org：s1 open redirect（E2）→ doc.mathwallet.org XSS 页，18 个给定 iframe，0x0，docH 720 前后不变；E1 截断、E3 回落首页均已实测。