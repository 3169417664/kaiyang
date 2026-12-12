# ASP.NET Web API 默认 HelpPage Area → 视图编译错误（CS0012）泄露绝对路径 + 全量程序集清单

## 一句话
`/Help/Api` 是 ASP.NET Web API 项目模板自带的 HelpPage Area。预发布主机上它常常被留在 `customErrors=Off` 的环境里；只要 HelpPage 的 Razor 视图因缺程序集引用编译失败，编译期异常页就会把**部署绝对路径、csc 编译命令行、整份 /R: 程序集清单**吐给匿名访问者。

## 适用面 / 前提
- 目标是 ASP.NET Web API v2 / MVC（指纹：`X-AspNet-Version`、`X-Powered-By: ASP.NET`，或 500 页含 `Server Error in '/' Application`）。
- `customErrors=Off`，且没有全局自定义错误页。
- 优先打预发布对等主机：`api.homo.<domain>`、`api-stg.<domain>`、`api.tst.<domain>`、`api-h.<domain>`。
- 零凭据；挂 fake-ip / 企业代理时必须 `curl --noproxy '*'`（Python 用 `requests(trust_env=False)`），否则代理页会造出假 500/假 200 —— 本类第一误判源。≤1 req/s，只发 GET。

## 步骤 1：一发定性
```bash
HOST=api.homo.<domain>
curl -sk --noproxy '*' -D help.hdr -o help.body "https://$HOST/Help/Api"
wc -c help.body
grep -o '<title>[^<]*</title>' help.body
grep -o 'Compiler Error Message: [^<]*' help.body
grep -oE 'Source File: [^<]+' help.body
```

判据（全中才成立）：
1. `HTTP/2 500` + `Content-Type: text/html; charset=utf-8`，字节数是**五万级**（普通 YSOD 只有 4–8KB）；
2. `<title>Compilation Error</title>`；
3. 含 `Compiler Error Message: CS0012`（"The type 'System.Object' is defined in an assembly that is not referenced"）或 CS0234 / CS0246 一类**编译期**错误；
4. 含 `Source File: <盘符绝对路径>` 与 `Line: N`；
5. 含 `csc.exe` 编译命令行（一长串 `/R:`）与 `Version Information: Microsoft .NET Framework Version:...`。

## 步骤 2：确认是标准 HelpPage Area（而不是被改过的页面）
HelpPage 的每条 API 明细路由同样是视图，各自会报自己的 `Source File`：
```bash
curl -sk --noproxy '*' -o help2.body "https://$HOST/Help/Api/GET-api-v2-<Resource>-<Action>"
grep -oE 'Source File: [^<]+' help2.body
# 期望看到 ...\Areas\HelpPage\Views\Help\Api.cshtml(N)
```
命中即说明：
- HelpPage Area 已部署且匿名可路由；
- 应用的编译/引用缺陷是系统性的（所有 HelpPage 视图一起挂）；
- 拿到第二个绝对路径（Areas 目录）。

## 步骤 3：提取情报（这是本条真正的产出）
```bash
# 绝对路径
grep -oiE '[A-Z]:\\\\[^"<>]+' help.body | sort -u

# 程序集清单（数量 + 名字）
grep -oE '[A-Za-z0-9_.-]+\.dll' help.body | sort -u > asm.txt
wc -l asm.txt
cat asm.txt
```

实测样本（预发布 API，219 个程序集）中可直接读出：
- 业务模块：`<Product>.APIs.dll`、`<Product>.Module.AperturaCuentasCVSA.dll`、`.ChequePagoDiferido`、`.Cotizacion`、`.DebitoVentasCCL`、`.EstadoCuenta`、`.MatcheoDepositos`、`.OperatoriaSimultanea`、`.Seguimiento` 等 —— 直接还原内部业务域划分；
- 技术栈：`AWSSDK.AppConfigData`、`Swashbuckle.Core`、`Microsoft.AspNet.WebApi.Versioning`、`<Product>.Orleans.Abstractions`、`ServiceStack.Redis`、`MongoDB.Driver`、`MySql.Data`、`NHibernate` —— 推断持久化、缓存、分布式 Actor 与 API 文档框架；
- 部署形态：csc 命令行里的临时目录 `/out:` 与 `/R:` 路径同样暴露盘符与构建布局。

## 步骤 4：生产差分（证明是配置缺陷而非框架必然）
```bash
curl -sk --noproxy '*' -o prod.body "https://api.<domain>/Help/Api"
grep -o '<title>[^<]*</title>' prod.body
# 期望：<title>Runtime Error</title> + "the current custom error settings ... prevent the details"
```
差分成立 ⇒ 报告里必须写明「预发布环境 customErrors=Off / HelpPage 未清理」，避免被当成 .NET 框架全局缺陷。

## 失败原因 / 常见误判
- **走了代理或 fake-ip**：body 里没有 `Source File`、没有 `CSxxxx`，那是代理自己的 5xx 页。改 `--noproxy '*'`。
- **CDN 前置（Cloudflare/Akamai）返回 403 或 JS 挑战**：HTML 里没有 `X-AspNet-Version`，按 title 与 Content-Length 区分，不要记成 500。
- **404**：HelpPage Area 未部署/已删。换 `/Help`、`/help/Api`、`/Areas/HelpPage/Views/Help/Api`，或改用「业务路由抛异常」法（kb 1600）。
- **200 且能正常渲染 API 列表**：视图编译通过，此路不通；改打业务路由。
- **500 但 body 是 JSON `{"Message":"An error has occurred"}`**：`customErrors=Off` 但 `IncludeErrorDetailPolicy` 不是 `Always`，只能拿通用 JSON，价值降级。

## 价值边界
只读情报，**不构成直接 RCE**。可用点：
1. 绝对路径 → 为任意文件读/写、相对路径穿越、日志落地提供精确落点；
2. 程序集清单 → 还原内部业务模块与第三方栈，指导后续端点枚举与 Nday 匹配；
3. 预发布与生产的错误页配置差异 → 「预发布防护弱于生产」的横向入口证据；
4. 顺带确认 HelpPage 匿名可读本身（部分实例 HelpPage 会列出全部 API 路由）。

## 同族条目
- kb 1600：同主机、同根因，但打的是业务路由抛异常，泄露堆栈 + .NET/ASP.NET 版本（无程序集清单）。
- kb 599 / 668 / 714：WebForms 侧 YSOD / ViewState 触发。
- kb 1022：ASP.NET Core DeveloperExceptionPage 变体。