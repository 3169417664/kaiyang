# 六合彩 49图商业盘源码行业弱凭据/密文情报（booan.com 免费源码专区）

## 前置条件
- 无需登录，公开页面直接可读。
- 工具：任意 HTTP 抓取（WebFetch / curl）。

## 复现步骤
1. GET https://booan.com/2664.html（「49图源码,六合彩图库源码,六合彩开奖网源码,修复版免费源码下载」）
2. 判据：正文 200，包含以下要素即收口成功：
   - 默认后台管理密码明文：`a12345678`（8 位纯数字）
   - 后台加密密文（base64）：
     `UixedjqQro6wezEWmA3nPfC5J8/0Y+mqIR8Ii6FAf1eA16RcLG/j+QdeI4FD6FFN4zZGgFWU3O9nh16la3940ezGVHRBVhweXaMTtcLYZC8YyStMIJcQBJnTNBUxen91yHo655VeUaA5ObP3Bo+E+FlpMt/EB5ksCXHseDUFJ04=`
   - web.config 数据库连接串密文（base64）：
     `lVcMhlV7fIIumjrOT6G3BQi7x68q9lRVI+Y5brLARHMCDFl5LQAq8fVmME5HaP1p80T//KARVCBhOBzO/yPfpjhVLp0KwaG/qiihKqYs5UFfZI437kn1ioUtg1aNwdAS2qSegy6q/jZfvOZBtwU5/x4DWmawlUIkWtP+g0ZLP3hYo=`
     解密后格式：`Data Source=.;Initial Catalog=H5KJ;User ID=bitop;Pwd=bitop123`
   - 架构说明：win2008 + IIS + SQL2008 + .NET 4.0/4.5.2/4.6.1（ExtensionlessUrlHandler-Integrated-4.0 / ManagedPipelineHandler / aspnet_regiis -i），前台 api 地址模式 admin.549.am，采集/SQLQuery1.sql 导库流程

## 可复用的模式判据（打同类六合彩/博彩盘时）
- 后台默认密码：8 位纯数字弱口令（如 a12345678）→ 加入后台爆破字典。
- DB 凭据模式：账号=库名（bitop）、口令=库名+123（bitop123）→ 内网 SQL Server / MySQL 凭据候选。
- 密文特征：web.config / 配置文件中出现的 base64 长密文（.NET RSA/DPAPI 加密）→ 拿到同类源码或配置泄露时按此格式尝试解密连接串。
- 前台 API 域名模式：admin.{数字}.am 这类硬编码域名需在源码中替换，可作为源码指纹识别。

## 局限 / 失败常见原因
- 该情报为 ASP.NET Framework 4.x 老架构盘，与 ASP.NET Core 6-8 + Linux/nginx 的新商业盘不是同款，凭据习惯仅作候选参考，不构成目标实际凭据。
- 页面若 403/被墙，换代理出口或镜像源码站（源码市场免费专区常有多站转载）。
- 解密 web.config 密文需同款 machineKey/加密实现，无源码时直接复用密文无效。