# 页型矩阵 v2（encoded_id / __mub 载荷 cookie，CloudFront 直连）

| 族 | 示例 | 状态 | x-content-type | x-powered-by | sink(user_id / iframe) |
|---|---|---|---|---|---|
| article（唯一 sink） | /best-no-appraisal-home-equity-loans/、/current-mortgage-rates/、/page/2/、/page/3/、/es/mejores-companias-de-alivio-de-deuda/ | 200 | article | Element | 有（`</script>` 未转义，0x0 iframe 进 DOM） |
| section | /tag/credit-cards/、/tag/credit-cards/?page=2 | 200 | section | Element | 无 |
| author | /author/denver-nicks/ | 200 | author | Element | 无 |
| author（下线） | /author/katy-steinmetz/ | 301 → https://money.com/ → homepage_v2 | — | Element | 无 |
| category-page | /banking/、/money/、/media/、/multimedia/、/news/ | 200 | category-page | Element | 无 |
| homepage_v2 | /、/es/ | 200 | homepage_v2 | Element | 无（仅 <a href> 属性注入，`"`→&quot;） |
| Element 静态/落地页 | /best-banks/、/best-colleges/、/subscribe/、/privacy/、/terms/、/changemakers/、/best-places-to-live/、/data-breach/ | 200 | 无 | Element | 无 |
| WordPress VIP | /money/html-sitemap/ | 200 | 无 | WordPress VIP | 无（不同栈） |
| programmatic /p | /p/、/p/best-banks、/p/best-credit-cards、/p/mortgage-rates | 200 | 无（application/json，body `{"location":""}`） | Phusion Passenger 6.0.1 | 不适用 |
| 空壳 | /lp/、/lp/funnel、/go/ | 200 | 无（text/html body 仅 "N/A"） | Phusion Passenger | 不适用 |
| 嵌入页 | /embed/ | 200 | 无 | Phusion Passenger | 无（ConsumersAdvocate.org noindex 内容） |
| AMP | /<article>/amp/ | 404 | 无 | Element | 不适用 |
| 不存在族 | /watch/、/topics/、/hub/、/video/、/money/news/ | 404 | 无 | Element | 不适用 |
| 品牌跳转 | /branded/splash | 400 | 无 | Phusion Passenger | 不适用 |

# 判据
- 只有 x-content-type: article 的 SSR 模板消费该 cookie：`dataLayer.push({ user_id: '<decoded cookie>' })`，单引号字符串，`</script>` 不转义。
- 两个 cookie 通道等效：encoded_id（原始 sink 输入）与 __mub（JSON `{"uid":"…"}`，需合法 JSON、无裸 `;`）；同时存在时 encoded_id 优先。
- article 族实例会在其它地方复用该 cookie（banner/panel 的 `/pr/…?encoded_id=` href），grep 计数会偏高（如 es 文章 mk=7），应以 `dataLayer.push({ user_id:` 上下文为准。
- homepage_v2 的 `<a href="https://money.com/pr/…?encoded_id=<值>">` 只是属性上下文污染，不能闭合属性或挂 iframe。
- Chromium 复核必须 --host-resolver-rules=MAP 域名 边缘IP，否则落到 CF challenge 页而非源站模板。

# 结论
sink 维度上"全站"不成立：article 之外不存在第二种 cookie 驱动 sink。新增确定性：article 模板族的覆盖比 #21184 更宽——西语站 `/es/{slug}/` 与 `/page/{n}/` 分页同样命中；但这些仍属同一 article 模板，不构成新模板，故不另报 finding。

# 未展开线索
- /p/{alias} 的 JSON location 字段（当前为空）若可被别名控制 → 开放重定向候选。
- /embed/ 的 ConsumersAdvocate.org 渲染层是独立第三方链路。
- sitemap-authors.xml 列出的作者页大量 301，存在陈旧路由面。
