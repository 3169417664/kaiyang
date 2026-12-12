# IIS/ASP.NET 源站 vhost 发现 + 不存在 .aspx 的 404 详细错误 YSOD 探针

> 定位：这是 ASP.NET `customErrors=Off` 家族里的**非侵入探测分支**——
> 不提交畸形 `__VIEWSTATE`、不构造异常参数，只发一条普通 GET，靠 404 的详细错误页取证。
> 与 id=665（根路径 500 缺失数据文件）、id=669（畸形 ViewState → 500）同族，但触发路径与本条判据不同：
> 本条状态码是 **404**，正文是「无法找到资源」+ BuildManager 栈，适合没有任何可交互表单/参数的 vhost。

## 1. 前置条件

1. 目标机器是 IIS + ASP.NET（`Server: Microsoft-IIS/*`、`X-AspNet-Version`、`X-Powered-By: ASP.NET`）。
2. 站点 `httpErrors` 配成 Detailed（或等价地把 404 交给 ASP.NET 处理）且 `customErrors` 不为 On —— 详细错误对匿名可达。
3. 有一个候选 Host 名可用：子域枚举、证书 SAN、被动 DNS、历史 FOFA/公开清单之外的推测。
4. 请求时必须能保持 `Host: <候选域名>`，且要能**绕过本机 mitm 代理**（`curl --noproxy '*'`），否则代理按 Host 分流会造成「命中源站」的假象。

## 2. 三态对照（判定 vhost 是否真在这台 IP 上）

设 `IP=121.207.254.151`，`REAL=service.gm.99.com`。

```bash
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'

# A) 候选 Host + 不存在的 .aspx
curl -s --noproxy '*' -m 20 -D- -A "$UA" -H "Host: $REAL" "http://$IP/Default.aspx" -o a.html
# B) 对照：随便一个不存在的 Host，同路径
curl -s --noproxy '*' -m 20 -D- -A "$UA" -H 'Host: nonexist-probe-abc.example' "http://$IP/Default.aspx" -o b.html
# C) 候选 Host 的根
curl -s --noproxy '*' -m 20 -D- -A "$UA" -H "Host: $REAL" "http://$IP/" -o c.html
# D) 跟踪处理器
curl -s --noproxy '*' -m 20 -D- -A "$UA" -H "Host: $REAL" "http://$IP/trace.axd" -o d.html
```

### 实测回显（本条目基线，逐字节复核过两次）

```
A) HTTP/1.1 404 Not Found          Content-Length: 3249
   Server: Microsoft-IIS/7.5       X-AspNet-Version: 2.0.50727     X-Powered-By: ASP.NET
B) HTTP/1.1 404 Not Found          Content-Length: 315
   Server: Microsoft-HTTPAPI/2.0   （无 ASP.NET 头 —— 该 IP 无 catch-all 站点）
C) HTTP/1.1 403 Forbidden          Content-Length: 36
   Server: Microsoft-IIS/7.5       X-Powered-By: ASP.NET
   正文：您无权查看此目录或页面。
D) HTTP/1.1 403 Forbidden          Content-Length: 2845
   Server: Microsoft-IIS/7.5       X-AspNet-Version: 2.0.50727
   正文：跟踪错误 / 跟踪设置禁止远程查看 trace.axd (出于安全原因)。然而可以通过在本地服务器计算机上运行的浏览器进行查看。
```

判读：

- B = 404/315B + `Microsoft-HTTPAPI/2.0` ⇒ 这台 IP 没有默认 catch-all 站点，Host 是唯一路由依据。
- A 出现 IIS + ASP.NET 头、字节数差异巨大（3249 vs 315）⇒ 该 Host 在 .151 上确实绑定了站点（vhost 存在），且详细错误生效。
- C 的 403+36B 是「根目录无默认文档且禁目录浏览」的 IIS 默认行为，**不代表站点无效**。
- D 的 403+「跟踪设置禁止远程查看」⇒ `trace.axd` 处理器存在但 `localOnly` 生效，XFF 伪造通常无效，不要再投入。

## 3. 404 YSOD 关键内容（一条 grep）

```bash
grep -aoE '无法找到资源|System\.Web\.[A-Za-z.]+|Microsoft \.NET Framework 版本:[0-9.]+|ASP\.NET 版本:[0-9.]+|customErrors[^<]*|源文件: [^<]*' a.html | sort -u
```

实测输出（去重）：

```
无法找到资源
System.Web.Compilation.BuildManager.CreateInstanceFromVirtualPath
System.Web.Compilation.BuildManager.GetVPathBuildResultInternal
System.Web.Compilation.BuildManager.GetVPathBuildResultWithNoAssert
System.Web.Compilation.BuildManager.GetVirtualPathObjectFactory
System.Web.HttpApplication.ExecuteStep
System.Web.HttpApplication.MapHandlerExecutionStep.System.Web.HttpApplication.IExecutionStep.Execute
System.Web.HttpApplication.MapHttpHandler
System.Web.UI.PageHandlerFactory.GetHandlerHelper
System.Web.UI.Util.CheckVirtualFileExists
Microsoft .NET Framework 版本:2.0.50727.8806
ASP.NET 版本:2.0.50727.8762
customErrors mode="Off"/&gt; 被配置为显示详细错误消息。请考虑在生产环境中使用 &lt;customErrors mode="On"/&gt; 或 &lt;customErrors mode="RemoteOnly"/&gt;。
```

注意：本例 `Util.CheckVirtualFileExists` 走到 `PageHandlerFactory.GetHandlerHelper` 后失败，
说明请求的是 **.aspx 虚拟路径**而不是静态文件；若换成 `.ashx/.asmx` 或任意子目录，栈会不同，
可用来判断站点是 WebForms 还是 MVC/WebAPI（MVC 走 `MvcHandler`/`DefaultControllerFactory`，参见 kb#530）。

## 4. 判据（全部满足才算本条成立）

1. 状态码 **404**（不是 500），`Server: Microsoft-IIS/7.5`，`X-AspNet-Version: 2.0.50727`，`X-Powered-By: ASP.NET`。
2. `Content-Length` 数千字节（本例 3249），正文 `<title>` 为「无法找到资源。」，不是 IIS 通用 404。
3. 正文含 `System.Web.Compilation.BuildManager.CreateInstanceFromVirtualPath` 等调用栈。
4. 正文含「Microsoft .NET Framework 版本:x; ASP.NET 版本:y」——可据此对照补丁表。
5. 页尾 HTML 注释明确写着 `customErrors mode="Off"`。
6. 同 IP 的未知 Host 回落 `Microsoft-HTTPAPI/2.0` 的 315B 404（证明 Host 判别有效，不是代理伪造）。

## 5. 与相邻条目的差异

| 条目 | 触发 | 状态码 | 额外泄露 |
|---|---|---|---|
| 本条 | 匿名 GET 不存在的 `.aspx` | 404 | 调用栈 + 精确 build 号；零输入、最不易被 WAF 拦 |
| kb#665 | 根路径读缺失的外部数据文件 | 500 | 物理绝对路径、`Temporary ASP.NET Files\App_Web_*.cs`、自研命名空间 |
| kb#669 | 畸形 `__VIEWSTATE` POST | 500 | Client IP/UA/Path、debug=true 时物理编译路径 |
| kb#530 | MVC Help 页 / 非法 Request.Path | 500 | 视图搜索路径、MVC 版本 |

选择顺序建议：先跑本条（单发 GET、最安全）拿版本与栈；确认是 WebForms 且页面有 `__VIEWSTATE` 后，再按 kb#669 深入；若根路径就 500 且有 IO 异常，按 kb#665 读。

## 6. 影响与边界

- 泄露：完整 System.Web 调用栈、精确 .NET 2.0.50727.8806 / ASP.NET 2.0.50727.8762、`customErrors=Off` 配置事实、站点存在的 vhost 绑定关系。
- **未**泄露：物理路径、machineKey、凭据、会话、业务数据；`/trace.axd` 为本机可见（403）。
- 等级：low / 情报级。可复用的下一步：
  - build 号对照微软补丁表 → 判断缺失更新；
  - 调用栈确认运行时分支（2.0 vs 4.x）与页面工厂类型，决定 ViewState 路线；
  - 把新命中的 vhost 追加到资产清单，继续目录/参数枚举；
  - 想要更高价值，配合 kb#665 的路径泄露或 kb#669 的 debug=true 路径，而不是在本条上反复打点。
