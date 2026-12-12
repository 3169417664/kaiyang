# SharePoint REST API 「全站开放」误判边界（实测记录）

目标：某银行门户（Azion CDN 前置，SharePoint 公开站点）
前提：Cookie: security=true + Accept: application/json;odata=verbose + curl --noproxy '*'

## 成立的部分（不要重复怀疑）
- GET /_api/web/currentuser            → 200 {"d":{"CurrentUser":null}}     匿名身份确认
- GET /_api/web/lists?$select=Title,ItemCount&$top=200 → 200 70687B，200 个列表
- GET /_api/web/lists(guid'<GUID>')/items?$top=N       → 200，业务列表匿名可读

## 不成立 / 不可用的部分（别再浪费时间）
| 路径 | 结果 | 结论 |
|---|---|---|
| /_api/web/siteusers            | 302 | 需认证，不可匿名枚举站点用户 |
| /_api/web/SiteGroups           | 302 | 需认证，不能匿名拿组成员 |
| 「Lista de Informações sobre o Usuário」列表 /items | 302 | 用户信息列表默认不可匿名读 |
| /_api/search/query?querytext='*' | 不返回匿名结果 | 搜索无法当作横向扩面入口 |
| 猜测/遍历非公开列表 items       | 401/403 | 只有访问者有权或误配匿名读的列表才 200 |
| 往站点写（POST lists/items、上传）| 401 | 只有读面开放，无写面 |

## 判读要点
1. 「currentuser=null + lists 200」只说明 **列表元数据** 泄露，不等于站点整体无认证。
2. 必须逐个列表打 /items 判可读性：200 且返回业务字段才算未授权读；401/403/302 是正常态。
3. 报告里要写清「哪些列表可读」这个闭集，不要用「SharePoint 未授权」一句话夸大覆盖面。
4. 302 出现时先怀疑：缺 Cookie security=true（CDN 前置）、或该端点本身就要求认证——两者要分开，
   用 `curl -i` 看 Location 是不是跳 /_forms/default.aspx 或 ADFS 登录，是则为后者。