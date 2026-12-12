# 非文章页 cookie 载体复核矩阵（encoded_id / __mub，直连 CF 边缘）

| 页型 | 路径 | 状态/体积 | cookie 消费点 | 转义 | 执行 |
|---|---|---|---|---|---|
| homepage_v2 | / | 200/293914 | 2 处 banner `<a href="https://money.com/pr/{pcu}?encoded_id=<值>">` | `"`→`&quot;`；`'` `<` `>` 原样但只在双引号属性内；无 user_id/dataLayer | 否（Chromium 无注入节点） |
| section | /tag/credit-cards/ | 200/176648 | 无 | — | 否（三档 md5 一致） |
| author | /author/denver-nicks/ | 200/137089 | 无 | — | 否（三档 md5 一致） |
| topic | /topic/*、/topics/* | 404/162374（/topic/x 无斜杠与 /section/x 均 301） | 页型不存在 | — | 否 |
| search | /search/?q= | 200/16060(无q)-19312 | q 反射进 value 与 JSON | `&#39;&gt;&lt;` 与 `\&#39;` 实体转义 | 否 |
| pr | /pr/{pcu}?encoded_id= | 302 | 302 到 /branded/splash?…&encoded_id=<规范化值> | 裸 `'`→`%27`，`;` 后拆成独立参数 | 否 |
| branded | /branded/splash?company_alias=… | 200/68053 | 内联 `page_id: '…encoded_id=<值>…'` + affiliate `href="/p/…?encoded_id=<值>"` | `'`→`%27`、`&`→`&amp;`，无 CSP/XFO | 否（含 /pr 302 链 Chromium 无标记） |
| 静态 | /best-banks/ | 200/268228 | 无（+264B 差异是广告位 id 随机） | — | 否 |
| 404 | 任意不存在路径 | 404/162374 | 无（md5 每请求不同=随机 nonce） | — | 否 |
| article（对照） | /current-mortgage-rates/ | 200 | `dataLayer.push({user_id:'<值>'})` | `'`/`</script>` 不转义 | **是**（Chromium window.__mk===1） |

# 判据
- 判 homepage 有反射不等于有 sink：必须看值落在 `<script>`/dataLayer 还是 `href` 属性；属性内的 `'` `<` `>` 无效，唯一能逃逸的是 `"`，而它被实体化为 `&quot;`。
- 判 /pr→/branded 链时必须观察服务端是否对原始 query 做 URL 规范化：本例裸 `'` 被改写为 `%27`，所以单引号串不破。
- md5 差异必须结合 size 与上下文：Element 404/静态页存在每次随机 nonce 与广告位 id，md5 不同不代表 cookie 生效。

# 结论
"cookie 驱动的全站注入口径"不成立：可执行 sink 仍只有 `x-content-type: article` 模板（含 /es/{slug}、/page/{n}）。#20979 的 homepage banner href 现象为属性级 URL 污染，#23541 的"仅文章页"指可执行 sink，二者不矛盾。

# 未展开线索（交规划者）
- /branded/splash 是第二个消费 encoded_id 的非文章页模板（page_id 单引号串 + affiliate href 传播），当前因 URL 规范化而安全；若存在双重编码（%2527）或其它规范化差异则有升级潜力。
- 该页无 CSP/XFO，payload 会沿 /p/…affiliate 链继续传播，是可追踪传播链而非执行链。
