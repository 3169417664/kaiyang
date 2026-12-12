识别到的真实参数（value=ZZbad 命中 400 即识别）：
- /articles: status, type, isInDepth, isShowInList, publishedAt（sort/category/search/lang/order 被静默忽略，无 ORDER BY 面）
- /hooks: category(必填非空), onlyValid(bool)
- /columns: status(PENDING|APPROVED|REJECTED, PENDING→401), ownerId, skip, take
- /notifications: category(system|events|appUpdate), skip, take
- /reactions: type(article|article_comment|topic…), id, deviceId
- /calendar/{date}: 严格日期正则；/articles/{id}、/events/side/{slug}: 路径参数参数化（含引号→404）
- POST /search/articles: query(string), type(enum 数组)

决定性负证据（均过 CF WAF）：
- /hooks?category=about-us'/**/OR/**/true-- → 200 []（基线 category=about-us → 200 4540B）
- /hooks?category=about-us'%0aOR%0a'a'='a → 200 []
- /columns?status=APPROVED&ownerId='%0aOR%0a'a'='a → 200 []
- /reactions?type=article&id='%0aOR%0a'a'='a&deviceId=x → 200 []
- /hooks?category=about-us'||U&"pg\005fsleep"(4)||' → 200 [], 0.3s 零延时
- POST /search/articles {"query":"bitcoin';/**/OR/**/true--"} → 200 []

WAF 与应用层区分：CF 403 5952B <title>Attention Required! | Cloudflare</title>；应用层 400 JSON Validation failed / 401 88B / 404 JSON / 500 57B unhandled。
HPP/类型混淆：status[]=PENDING 数组被丢弃→回落默认 APPROVED/PUBLISHED（无草稿泄露）；take>100→400 too_big；负值/NaN/Infinity→400。
唯一异常：%00 在 hooks category、columns ownerId、reactions id → 500 {"unhandled":true}（3/3 稳定，无 SQL/栈回显，判为 NUL 进 DB 绑定参数的未捕获异常）。