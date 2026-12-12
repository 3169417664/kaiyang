## 目标与入口
- POST https://nicedao.org/backapi/login
- POST https://test.nicedao.org/backapi/login（同构建、响应逐字节一致）
- 前端真实请求体：FormData，字段 username / password（admin bundle 里 Pc=e=>{new FormData; append(r,e[r])}）
- 响应头：HTTP 200, content-type: text/plain; charset=utf-8, server: cloudflare, access-control-allow-origin: *

## 测试矩阵（62 组，prod+test 各一遍）
1) 结构基线：假凭据、缺 username、缺 password、双空、单侧空、多余字段(Status/Token/role)、字段顺序、重复字段、username[] 数组、大写字段名、值内 CRLF
2) Content-Type：urlencoded / text-plain / 无 CT / multipart 无 boundary / multipart+charset / JSON(object,array,null,number,{"$ne":null})
3) 注入：两字段分别单引号、反斜杠、'--、布尔真 admin' AND '1'='1 vs 假 '1'='2、' OR '1'='1、admin') OR ('1'='1、' OR '1'!='2、双引号、分号、NULL 字节、全角、中文、5000 字符、数字、字段内 JSON 串、UNION SELECT、LIMIT
4) 位置：query string（空 body/混合 multipart）、X-Username/X-Password 头、Cookie、GET
5) 存在性 oracle：已注册地址 0x9db8bf1a01582d999ccddfa92e95c395fb74350c（仍配错误口令）vs 随机用户名，各 3 次

## 结果（唯一两种响应）
- 57 组 → 200 / 67B: {"code":50,"message":"参数错误","data":{"Status":0,"Token":""}}
- 5 组（仅 JSON）→ 200 / 59B: {"code":30,"message":"不支持application/json","data":""}
- 无 SQL/ORM 报错（正则命中 0）；无真假条件长度/状态码分叉；耗时 0.70–4.01s 无线性关系；已知用户与随机用户响应体相同、耗时重叠。
- 结论：handler 把所有失败收敛到 code=50，不发 Status/Token，无法绕出 adminToken；登录输入面已探透，不要重复。

## 后续可用线索
- 前端 login 组件不校验 code，直接读 data.data.Status（localStorage 键 isAddress）与 data.data.Token → 成功分支预期 code=20。
- GET /backapi/login 也被路由接受并同样返回 code=50，说明该路由未限定方法（其它 backapi 方法可能同样方法无关）。