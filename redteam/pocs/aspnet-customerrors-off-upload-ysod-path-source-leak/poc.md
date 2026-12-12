# ASP.NET 报单表单上传非法扩展名 → 500 详细 YSOD 直出物理路径/源码行/堆栈/版本（customErrors=Off）

## 适用面
- 任何允许匿名提交 multipart 上传的 ASP.NET WebForms 表单（报单/注册/进件/留言等）；
- 站点 customErrors mode=Off（或未配置且脱机错误页未自定义），未处理异常会把详细 YSOD 直出给匿名访问者。

## 已验证入口与环境
- 入口：https://wdsdm.fenrunbao.cn/register.aspx?jg=JG000010（公开报单页，无需登录，?jg= 为代理机构参数）
- 错误页自曝环境：Microsoft .NET Framework 4.0.30319；ASP.NET 4.7.3930.0（WebForms + ViewState，IIS/Windows）
- 部署结构：H:\188071(<客户名>_wdsd)\m\，上传目录 upload/news/，落盘命名规则 A_yyyyMMddHHmmss.<ext>

## 前置条件
1. 目标页匿名可 GET，表单 enctype=multipart/form-data 且含 __VIEWSTATE 等隐藏域；
2. 服务端把上传文件 SaveAs 到磁盘，且对非法/危险扩展名抛出未处理异常（本例 UnauthorizedAccessException）；
3. customErrors 未屏蔽异常细节。

## 复现步骤
### 1) GET 页面，提取隐藏域与字段名
```
GET /register.aspx?jg=JG000010 HTTP/1.1
Host: wdsdm.fenrunbao.cn
User-Agent: Mozilla/5.0
Connection: close
```
从 200 HTML 提取：__VIEWSTATE（若还有 __EVENTVALIDATION 一并提）、业务隐藏域 dailishang=JG000010，确认文件域字段名（本例 PictureFile1/2/3）与全部必填文本域。

### 2) POST 完整 multipart，主文件域放非法扩展名
POST /register.aspx?jg=JG000010，Content-Type: multipart/form-data; boundary=----X。body：
- 回填第 1 步全部隐藏域原值（__VIEWSTATE 必带，否则按钮事件不触发）；
- dailishang=JG000010；
- 所有必填业务域照常填写（如 shname=probeXXXXXX、mobile、email 等）；
- PictureFile1 = probe_x.aspx（内容任意，扩展名选 aspx/asp 等受限扩展名最容易触发写盘异常）；
- PictureFile2/3 = 合法 jpg（避免其余文件域先报错）。

python3 requests 直连（绕过本机代理）即可，无需 Cookie。

### 3) 读 500 响应判泄漏
实测返回 HTTP/1.1 500 Internal Server Error，详细 YSOD 四段齐全：
- 异常：「对路径"H:\188071(<客户名>_wdsd)\m\upload\news\A_20261104052241.aspx"的访问被拒绝。」→ 物理盘符、部署目录、上传目录、落盘文件名规则；
- 源错误：行 219: this.PictureFile1.PostedFile.SaveAs(System.Web.HttpContext.Current.Request.MapPath("upload/news/") + strfilename); 同屏源码可见扩展名校验已被注释（//if (!flag)）；
- 源文件：h:\188071(<客户名>_wdsd)\m\register.aspx.cs 行:219；
- 堆栈：[UnauthorizedAccessException] → register.UpImg1() → register.cz_btn_ServerClick()；
- 版本信息：Microsoft .NET Framework 4.0.30319; ASP.NET 4.7.3930.0。

## 判据（什么算命中）
- 500 页面是详细 YSOD（「"/"应用程序中的服务器错误」+ 源错误/源文件/堆栈/版本信息四段齐全），而不是友好错误页；
- 至少拿到 物理路径 或 源文件路径+行号 之一 → info-leak 成立。

## 失败时的常见原因
- customErrors=On / 配置了自定义错误页 → 只回友好页：换其它能抛未处理异常的入口（类型转换、路径参数、不存在的 aspx、其它带 SaveAs 的表单）；
- __VIEWSTATE 未回填或过期 → 500 但异常是 ViewState MAC 验证失败，虽也能泄版本/堆栈但拿不到业务源码行；务必现场 GET 取新 VIEWSTATE 后立即 POST；
- 必填域缺失 → 服务端在业务校验阶段就 return，没走到 SaveAs；把页面所有必填域填全再发；
- 走了本机代理 / CDN 分流 → 代理按 Host 改写造成假象；用 python3 requests 或 curl --noproxy '*' 直连。

## 情报价值与下一步
- 物理路径 + 落盘命名规则可直接支撑后续路径穿越/写文件定位/读文件类攻击；
- 源码行显示扩展名校验已被注释（//if (!flag)），提示业务层可能不做扩展名限制；.aspx 落盘被拒更可能是 SaveAs/IIS 对危险扩展名的写保护或目录 ACL，而非业务校验——可用 ashx/asa/cer/config、双扩展名等继续实测上传控制是否真实存在；
- WebForms + ViewState + 已知 .NET 4.0.30319/ASP.NET 4.7.3930.0：后续若能拿到 machineKey（WebResource.axd 反序列化面等），可升级为 RCE 判定。