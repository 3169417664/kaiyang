# NMCHK6/.NET 商业盘公开源码泄露检索——负面情报（被动、零发包）

## 结论
NMCHK6 / 新澳门六合彩 / WG-lobby 系 .NET 商业盘在公开 web/代码平台零泄露。同品类（六合彩信用盘）GitHub 泄露生态全部为 PHP 系，与本盘 ASP.NET Core MVC 栈不同源。被动源码情报路线对该族管理线收口；泄露面（若有）在网盘/Telegram/闲鱼等封闭渠道。

## 前置条件
- 无需任何凭据、不对目标发包（纯第三方平台检索）
- GitHub code search 需 token（本机无时走免凭据渠道）
- 本机如有代理环境，注意 curl 可能被代理页污染（对照判定）

## 复现请求与判据
1. 仓库级检索（无泄露仓库）：
   GET https://api.github.com/search/repositories?q=NMCHK6&per_page=20 （UA: Mozilla/5.0）
   → {"total_count":0,"items":[]}；q=PlaceBet+Confirmbet→0；q=wg-lobby→仅 2 条无关
2. 平台独有字符串未被公开网页索引：
   Bing zh-CN 搜 "UnCheckBetting"、"currentPk"、"AjaxLogin 六合彩" → 均「没有与此相关的结果」
3. grep.app 免凭据代码检索（不可用）：
   GET https://grep.app/api/search?q=NMCHK6 → 200 但返回 Vercel Security Checkpoint HTML（被拦，非结果）
4. Sourcegraph 公共索引（仅 OSS）：
   GET https://sourcegraph.com/search/stream?q=context:global+UnCheckBetting&v=V3 → data: {"done":true,"matchCount":0}
5. 同品类生态对照：
   GET https://api.github.com/search/repositories?q=信用盘+六合彩 → 全部 PHP（suxi22ss-bot/hklhc、dianbao2600/lhcontrol channel600、49tuku/xinyongpan3、pggames88/pg 等），无任何 .NET 盘

## 其它渠道不可用性（本机实测）
- gitee so.gitee.com → Indexea SPA，/v1 无凭据 API 不可用
- searchcode.com/api/codesearch_I → 404
- html.duckduckgo.com → anomaly 反爬页

## 常见失败/误判原因
- grep.app 返回 200 + 大体积 HTML 时是 checkpoint 页不是搜索结果，别当 0 命中
- Bing 0 结果仅代表「未被网页索引」，网盘/IM 渠道不在其内
- GitHub 仓库搜索匿名限 60 次/小时，超限返回 403 不是 0 命中

## 证伪条件
拿到 GitHub token 跑 code search，或在网盘索引/Telegram 渠道搜出同款 .NET 仓库，即推翻本结论。

## 联动线索
booan 老盘公开惯例「前台 api 地址 admin.549.am」= 管理后台独立 vhost 模式，可类推本族管理后台为独立 vhost。