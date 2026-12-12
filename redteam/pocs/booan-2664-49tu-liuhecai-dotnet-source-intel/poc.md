booan.com/2664.html（2026-01-10 更新，免费）原文关键情报：
- 环境：Windows 2008 + SQL 2008，IIS，需装 .NET 4.0 / 4.5.2 / 4.6.1（aspnet_regiis -i）
- 后台管理默认口令：a12345678（页面附密文 UixedjqQro6wezEWmA3nPfC5J8/0Y+mqIR8Ii6FAf1eA16RcLG/j+QdeI4FD6FFN4zZGgFWU3O9nh16la3940ezGVHRBVhweXaMTtcLYZC8YyStMIJcQBJnTNBUxen91yHo655VeUaA5ObP3Bo+E+FlpMt/EB5ksCXHseDUFJ04=）
- 数据库配置（解密后）：Data Source=.;Initial Catalog=H5KJ;User ID=bitop;Pwd=bitop123（SQL Server）
- 两套程序：①「双六合+新后台」（直接替换后台地址）②另一套多带一个 api（替换 js 里 api 网址，web.config 里填 database=数据库名）
- 前台取请求地址示例：https://admin.549.am
- 常见错误：500.19 删 web.config；ExtensionlessUrlHandler 报错=ISAPI/CGI 未装 .NET4.0
- 源码本体需登录 booan 下载（posts-pay 门）
交叉：连接串用户名 bitop 与 mm555.co admin 线候选账号 bitop 同名（i2965 曾试 bitop+弱口令全 miss；本轮 bitop/a12345678 亦 miss）。