# WordPress 首页源码泄露调试/性能信息：Redis 对象缓存组件精确版本 + 缓存对象数 + 每页 DB 查询数

## 一句话
WordPress 站点把调试与性能统计**直接输出到前端源码**：`</body>` 前的 `<script>console.log("数据库查询：3次 | 页面生成耗时：1143.54ms")</script>`，以及 `</html>` **之后**的 HTML 注释
`Performance optimized by Redis Object Cache ... 使用 Predis (v2.4.1) 从 Redis 检索了 2982 个对象（2 MB）。`
浏览器不渲染 `</html>` 之后的内容，但 `curl`/`view-source` 一取就有 —— 这是**容易被漏掉的泄露位置**。

## 前置条件
- 零账号 / 零 Cookie。
- 首页可访问；`curl -sk --noproxy '*'` 直连源站（被 CDN 前置时用 `--resolve` 钉源站 IP + 正确 Host）。
- 单发即可，无需爬取。

## 步骤

### 1) 取首页原始字节（不要只看渲染结果）
```bash
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36'
H='https://<host>'
curl -sS -k --noproxy '*' -A "$UA" "$H/" -o home.html -w '[%{http_code} %{size_download}B]\n'
```

### 2) 定位两条泄露（一条在 `</body>` 前，一条在 `</html>` 之后）
```bash
# A. 调试/性能 console.log
grep -nE '数据库查询|页面生成耗时|console\.log' home.html | tail -5

# B. HTML 结束标签之后的注释（grep 也要扫文件尾部，别只看 head）
tail -c 1200 home.html
#  或精确匹配
perl -0777 -ne 'print $1 if /<\/html>(.*)$/s' home.html
```
命中形态（示例）：
```html
<script type="text/javascript">
        console.log("数据库查询：3次 | 页面生成耗时：1143.54ms");
    </script>
```
```html
</html><!--
Performance optimized by Redis Object Cache. Learn more: https://wprediscache.com

使用 Predis (v2.4.1) 从 Redis 检索了 2982 个对象（2 MB）。
-->
```

### 3) 官方支持声明即可自证（无需读源码）
插件文档里明确了这个注释块："Performance optimized by Redis Object Cache" + 对象计数 + 客户端版本，是 `WP_REDIS_DISABLE_BANNERS` 为假时的默认行为。所以这条不需要靠猜 —— 看到原句就是插件自己输出的。

## 判据表
| 观测 | 结论 |
|---|---|
| `</html>` 之后存在 Redis Object Cache 注释块 | 站点启用该插件且未关闭 banner |
| 注释内含 `Predis (vX.Y.Z)` 或 `PhpRedis (vX.Y.Z)` | **缓存客户端精确版本**（版本锚点，可直接对 CVE / 已知 bug） |
| 注释含 `retrieved N objects (M MB)` | 缓存规模（N 越大说明 Redis 承载越重、越可能是唯一数据通路） |
| `console.log("数据库查询：N次 ...")` | 每页 DB 查询数与生成耗时；N 偏低 + 有 Redis 缓存 ⇒ 说明命中率高，别指望靠打库拖垮 |
| 同一 IP 另一 Host 出现同句（仅数值不同） | 同一个 WP 实例，情报可跨 Host 复用 |
| 注释块不存在 | 站点未用该插件，或已设 `WP_REDIS_DISABLE_BANNERS=true`；本条不成立 |

## 影响与升级路径
- 单看是 **low**：版本号 + 缓存规模 + 性能指标。
- 真实价值是**版本锚点**：拿到 `Predis vX.Y.Z` / `PhpRedis vX.Y.Z` 后可直接对已知问题清单；拿到对象数可判断"缓存是唯一数据源"还是"仅加速"。
- 同页若还有 WP 版本、插件版本（generator meta / `?ver=` 静态资源），合起来就是一份完整的组件清单 —— 用于筛选"目标版本落在某个已知问题区间"。
- **不要**把对象数/耗时写成"信息泄露导致数据泄露"；它泄露的是**运维指标**，不是业务数据。

## 与「WordPress 用户枚举」的关系（去重说明）
本条**不覆盖** `GET /wp-json/wp/v2/users` 匿名枚举 —— 那条已有两条更完整的条目（端点级鉴权四态判据 + Basic Auth 口令验证面；以及通用 REST 数据收割脚本）。本条的独立价值只在**首页源码里的调试/性能注释**这一处位置与判据。

## 常见失败原因
| 现象 | 原因 / 处置 |
|---|---|
| grep 不到注释 | 注释在 `</html>` **之后**，很多工具/渲染器会截断；用 `tail -c` 或 `perl -0777` 取文件尾 |
| 只拿到 CDN 缓存页 | `--resolve host:443:<源站IP>` 钉源站；CDN 边缘页常被精简过 |
| 看到 `Redis Object Cache` 字样但无版本/计数 | banner 被关闭或插件降级为 drop-in 精简模式 |
| 页面走代理后体积/内容不一致 | `--noproxy '*'` 直连，代理会改写/剥离注释 |
| 以为是主题自己打印的 | 主题若要打印，不会引用 `wprediscache.com` 域名；原句是插件 banner 固定文案 |