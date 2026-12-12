# Spinnex CMS：/Home/Erro 匿名回显未处理异常原文（customErrors=Off）

## 结论
Spinnex CMS（ASP.NET MVC + ASPX 视图引擎）的通用错误页 `/Home/Erro` 对**未认证用户返回 200**，
正文直接给出未处理异常原文，包含：
- 视图虚拟路径：`~/SpinnexContent/nossosservicos/diferenciais/evolucao.aspx`
- 视图引擎搜索位置清单（`The following locations were searched: …`）
- 由此可反推内容目录结构（`SpinnexContent/<栏目>/<子栏目>/`）

同时 `/Home/Erro` 就是非法参数请求的 302 落点 → 该站 `customErrors` 未开启（典型 dev 配置），
任何能触发未处理异常的输入都会把内部细节回显给匿名访问者。

风险面：视图/目录结构测绘、为路径猜测与模板注入面定位提供线索。
本次未取得凭据或客户数据，故严重度 low（配置缺陷型信息泄露）。

## 前置条件
- 目标是 Spinnex CMS：URL 形如 `/Home/<Action>`，静态内容目录固定 `SpinnexContent`。
- 目标是 dev/测试实例（主机名常带 `-dev` / `-homo` / `-stg` / `extsuprim` 之类环境段）。
- 无需账号、Cookie、Token。
- 本机挂代理/代理池时必须 `curl --noproxy '*'`（或 requests `trust_env=False`），
  否则代理错误页会造成假 200；请求间隔 ≥5s，避免边缘重置连接。

## 复现步骤

### 1) 一发定性
```bash
curl -sk --noproxy '*' -D - "https://<HOST>/Home/Erro"
```

命中判据（三条同时成立）：
- `HTTP/1.1 200 OK`、`Content-Type: text/html`
- 正文含 `or its master was not found or no view engine supports the searched locations`
- 正文含 `The following locations were searched:` 且带 `~/SpinnexContent/...`

实测回显片段（去标签后）：
```
Ops! The view '~/SpinnexContent/nossosservicos/diferenciais/evolucao.aspx'
or its master was not found or no view engine supports the searched locations.
The following locations were searched:
~/SpinnexContent/nossosservicos/diferenciais/evolucao.aspx
```
（实测 Content-Length 34255B，两次独立请求文案一致）

### 2) 佐证 customErrors 未开启
```bash
curl -sk --noproxy '*' -D - "https://<HOST>/Home/NoticiaBanner?idNot=7842%27"
```
预期：`HTTP/1.1 302 Found`、`Location: /Home/Erro`。
其它同样会抛异常的取值（`99999999` / `7842abc` / `7842.0` / `7,842`）应得到相同 302，
说明「异常 → 错误页」是常规路径而不是特例。

### 3) 稳定性确认
同一 `/Home/Erro` 连发两次，比较正文长度/md5：一致 → 非缓存、非一次性。

### 4) 结果利用
- 提取视图虚拟路径与 `SpinnexContent/<栏目>/<子栏目>/` 层级，扩充目录/视图字典。
- 继续在其他 Action 上找未处理异常出口（参数类型不匹配、缺必填参数、超长值、小数/逗号数字），
  观察同一错误页能否回显更多路径或堆栈信息。

## 判据 / 失败原因
- 若 `/Home/Erro` 返回通用文案（不含 view 路径与异常类型），或对匿名返回 302/500 空白页
  → 已修复（`customErrors=RemoteOnly` + 统一错误页），结论不成立。
- 若带单引号的请求被前置 WAF 拦成 4xx → 跳过第 2 步，仅用第 1 步定性即可。
- 若拿到的是代理自己的错误页（假 200 / 假 502）→ 检查是否漏加 `--noproxy '*'` /
  `trust_env=False`。

## 修复建议
`web.config` 设 `<customErrors mode="RemoteOnly" />`（或 `On` 并对所有异常统一重定向到
不含技术细节的静态错误页），生产与 dev 保持一致；关闭 `debug="true"`。

## 参考（库内同类通用打法）
- `aspnet-customerrors-off-yellow-screen-stacktrace-sourcepath`（WebForms YSOD 通用触发）
- `tandem-get-yellowpage-physical-path-dotnet-version-leak`（纯 GET 黄页取物理路径）
- `aspnet-webapi-customerrors-off-prestaging-vs-prod-ysod`（预发布 vs 生产差分取证）