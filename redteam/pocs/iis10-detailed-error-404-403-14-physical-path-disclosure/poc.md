# IIS 10.0 Detailed Error 未关闭 → 匿名泄露服务器物理路径与内部站点目录名

## 一句话

源站把 IIS 的 `httpErrors` 保持在 `errorMode="Detailed"`（或未配置自定义错误页 / 未收敛 `existingResponse`），
于是对**任意不存在的路径**直接返回 IIS 自带详细错误页：

```
<title>IIS 10.0 Detailed Error - 404.0 - Not Found</title>
Detailed Error Information:
Module            IIS Web Core
Notification      MapRequestHandler
Handler           StaticFile
Error Code        0x80070002
Requested URL     https://<HOST>:443/<请求路径>
Physical Path     <盘符>:\WebSite\WwwMaster\<内部站点目录名>\<请求路径>
Logon Method      Anonymous
Logon User        Anonymous
```

一次零凭据 GET 即拿到：**服务器盘符、Web 根路径、内部站点/应用目录名、IIS 模块与处理器映射、匿名登录方式**。

## 前置条件

- 源站是 IIS（7 / 8 / 8.5 / 10 都可能出同类页；本条实测为 **IIS 10.0 + ASP Classic**）。
- 前置 CDN/WAF（本条为 Akamai）**放行任意路径到源站**、不把自己的错误页盖上去。
- 零认证：不需要账号 / Cookie / Token / 自定义头。
- 本机挂代理或 fake-ip 时**必须 `curl --noproxy '*'`**，否则拿到代理页/代理自造 404，会造成假阴性——这是本类第一误报源。
- 只读 GET，间隔 ≥1s；不要用它做任何写操作。

## 复现步骤

```bash
HOST=www.example.com
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36'

# 1) 一发定性：任意不存在路径
curl -sk --noproxy '*' -A "$UA" -D hdr404.txt -o b404.html \
  -w '%{http_code} %{size_download}\n' \
  "https://$HOST/zzz-not-exist-991"

grep -aiE 'IIS [0-9.]+ Detailed Error|Physical Path|Module |Notification|Handler|Error Code|Logon Method' b404.html
```

实测回显形态（约 4.9 KB）：

```
HTTP/2 404
content-type: text/html; charset=utf-8

<title>IIS 10.0 Detailed Error - 404.0 - Not Found</title>
...
Module            IIS Web Core
Notification      MapRequestHandler
Handler           StaticFile
Error Code        0x80070002
Requested URL     https://www.example.com:443/zzz-not-exist-991
Physical Path     W:\WebSite\WwwMaster\<SiteDirName>\zzz-not-exist-991
Logon Method      Anonymous
Logon User        Anonymous
```

```bash
# 2) 目录存在性 + 同一物理路径（403.14 = 目录真实存在但禁列）
curl -sk --noproxy '*' -A "$UA" -o b403.html \
  -w '%{http_code} %{size_download}\n' \
  "https://$HOST/includes/"

grep -aiE 'Detailed Error|Physical Path|DirectoryListingModule' b403.html
```

实测回显形态（5131 B）：

```
HTTP/2 403
<title>IIS 10.0 Detailed Error - 403.14 - Forbidden</title>
Module            DirectoryListingModule
Notification      ExecuteRequestHandler
Handler           StaticFile
Error Code        0x00000000
Requested URL     https://www.example.com:443/includes/
Physical Path     W:\WebSite\WwwMaster\<SiteDirName>\includes\
```

```bash
# 3) 源站指纹旁证（可选）：根页若为 ASP Classic 常只剩一个 JS 跳转
curl -sk --noproxy '*' -A "$UA" -D - "https://$HOST/" | head -20
#   HTTP/2 200, ~109B, set-cookie: ASPSESSIONID...；
#   body: <script>window.parent.location='http://www.example.com';</script>
```

## 判据

| 观察 | 结论 |
|---|---|
| 404 + title `IIS <ver> Detailed Error - 404.0` + `Physical Path <盘符>:\...` | 成立；路径不存在，但物理根与站点目录名已泄露 |
| 403 + title `IIS <ver> Detailed Error - 403.14` + `Physical Path ...\` | 该目录**真实存在**、目录浏览被禁（存在性 oracle） |
| 403.16 / 401.x 等其它 4xx Detailed Error | 同样成立，可按 Error Code 反推配置（如客户端证书、认证方式） |
| 404/403 但有自定义页、无 `Physical Path` | `errorMode=Custom` 或已配自定义错误页 → 本条不适用 |
| 固定长度页 + `Server: AkamaiGHost` / `X-Azure-Ref` 等且无 IIS 头 | 边缘未放行到源站：改 `--resolve <HOST>:443:<ORIGIN_IP>` 或换出口 |
| 代理页 / 连接被重置 | 漏 `--noproxy '*'` |

注意：**404 也可能是真详细页**，不要一看 404 就当阴性对照放过；判据看正文里的 `Physical Path` 行。

## 泄露出的信息怎么用

1. **物理路径** → 定位 Web 根、`bin/`、`App_Data/`、`includes/` 的实际层级；给任意文件读、路径穿越、SMB/共享读、SQL 侧读文件提供准确的绝对路径模板（`<盘符>:\...\<站名>\web.config`）。
2. **内部站点目录名** → 暴露业务线命名（多业务站点常同挂一个 `WwwMaster` 根下），可推断兄弟站点与虚拟目录布局，扩大 recon 面。
3. **403.14 vs 404.0** → 稳定的目录存在性判定，用于目录爆破时把“目录存在”与“路径不存在”严格区分开，比状态码字典更可靠；403.14 同时说明 `DirectoryListingModule` 在管线里，可再尝试变体/尾斜杠/`::$DATA` 等。
4. **Module / Handler / Logon Method** → 确认是否为纯静态处理（`StaticFile`）还是 ASP Classic（`ASPSESSIONID` cookie、`*.asp` 走 ISAPI），判断能否转向该站点其它应用层漏洞。

## 边界

- 本条**不提供任何权限**，只是情报。别再往上臆造“可读 web.config”——能否读要单独验证（IIS 默认会拦住 `.config`）。
- 客户名 / 真实路径在入库时已脱敏，复现时以实际回显为准，不要套模板。