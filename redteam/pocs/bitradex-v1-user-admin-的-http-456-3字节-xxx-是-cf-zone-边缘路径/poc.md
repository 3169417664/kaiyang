## 复现
```powershell
curl.exe -sS -k --noproxy "*" -D h_ai.txt "https://app.bitradex.ai/v1/user/admin/detail" -H "User-Agent: $env:ARTEX_UA"
# -> HTTP/1.1 456 ; Content-Type: text/plain ; Content-Length: 3 ; body "xxx" ; 无 X-Trace-ID
curl.exe -sS -k --noproxy "*" -D h_com.txt "https://app.bitradex.com/v1/user/admin/detail" -H "User-Agent: $env:ARTEX_UA"
# -> HTTP/1.1 200 ; body {"code":499,"msg":"Illegal request."} ; X-Trace-ID: ... ; cf-cache-status: DYNAMIC
```

## 多域矩阵（同路径 /v1/user/admin/detail）
| 域 | HTTP | body | origin 头 |
|---|---|---|---|
| app.bitradex.ai | 456 | xxx | 无 |
| www.bitradex.ai | 456 | xxx | 无 |
| app.bitradex.mobi | 403 | 403 | 无 |
| app.bitradexapp.com | 432 | 432 | 无 |
| app.bitradex.com | 200 | {"code":499} | 全有 |

## 形状矩阵（.ai）
456：admin / adminz / administrator / admin/detail / Admin/detail / aDmin/detail / ADMIN/detail / adm%69n / admin%2Fdetail / //admin/detail / admin/detail.js|.css|?x=1
放行到 origin：Admin(499) / ADMIN(499) / Adminz(499) / admi(401) / xadmin(401) / xadmin/detail(401)
其它服务：/v1/spot/admin/x(404) /v1/otc/admin/x(499) /v1/risk/admin/x(499) —— 无 456

## 结论
456 = 边缘 URI 字符串规则（CF zone 或 CF 后自建边缘），非 origin 影子路由。origin 对 /v1/user/admin* 的真实响应是 499 Illegal request（JWT 解析前的段级门）。456 不可作为管理面探测的旁路信标。