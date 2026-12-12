# 页型覆盖矩阵（encoded_id 载荷 cookie 已写入，CloudFront 直连绕 CF）

| 页型 | 示例 | x-content-type | dataLayer.user_id | DOM own iframe |
|---|---|---|---|---|
| article | /best-rewards-credit-cards/、/student-loans/、/2027-inflation-predictions/ | article | 有（未转义 sink） | 有 0x0 __control |
| homepage | / | homepage_v2 | 无 | 无（href 里 marker=2，`"`→&quot;） |
| category | /credit-cards/、/personal-finance/、/credit/、/credit-score/、/building-credit/、/identity-theft-protection/ | category-page | 无 | 无 |
| Element 落地页 | /best-banks/、/best-colleges/ | 无 | 无 | 无 |
| 404 | /this-page-should-404-xyz/ | 无 | 无 | 无 |
| 搜索 | /search/?q=credit | 无（Passenger 6.0.2） | 无 | 无 |
| 跳转 | /pr/{pcu} → /branded/splash | 无（Passenger） | 无 | 无 |

# 关键判据
- article 模板族比"文章页"字面更宽：best-* 落地页也返回 x-content-type: article 并命中 sink。
- homepage 的 banner/panel <a href> 会把 __mub.uid / encoded_id 原样注入到 `?encoded_id=` 参数，但 `"`→`&quot;`、处于属性上下文（非 <script>），无法闭合属性/挂 iframe；仅可污染外链 href。__mub 值须为合法 JSON 且不得含裸 `;`（用 %3B），否则 SSR 整段丢弃。
- 真实 CF 通道：/pr 无参数 302 正常，带 encoded_id 参数（即使无害 abc）即 403 cf-mitigated: challenge；headless/headed Chromium + 真实 UA 均未自动通过，需要带 cf_clearance 的会话才能复现投递。

# 结论
"一次点击写 encoded_id → 任意页面执行 JS" 的"全站"判据不成立：只有 article 模板有 SSR sink。想让链覆盖首页/分类页，需要另找非 article 模板的 sink（现存负面情报 657 已覆盖 best_banks_2024_kv_ad 与 homepage __mub href 两条分支）。