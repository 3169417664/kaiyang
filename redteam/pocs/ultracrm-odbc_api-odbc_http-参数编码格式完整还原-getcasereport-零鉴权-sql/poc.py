# odbc_api 协议还原（离线逆向 ctstools.js + pcap 实例验证）

## 请求形态
POST /system/odbc_api/{method}/tonethink/{seg}
Content-Type: application/x-www-form-urlencoded
body: odbc_http=<编码串>
需会话：Cookie UltraCRMSID_28080 + Token 头（=SID） + Authorization: 2.<base64(192B加密blob)>（服务端 check_session 命令可重发同一 blob）。
零头实测：{"msg":"未授权用户请求登录","code":400,"errorCode":401} → odbc_api 有鉴权；零鉴权请改打 /webcall/chat/user/getCaseReport（finding 206/2046）。

## method（SqlCommand 9 个方法，JS 内 myHttpPost 调用点）
map(sql) / list(sql) / datatable(table,sql) / getDataGrid(table,field,filter,key,start,page) / update(sql) / execute(sql) / dt_update(table,filter,data) / map_update(table,filter,data) / getTableInfo(cmd,table,field)

## odbc_http 编码算法（JS 类 g/st/Mt/Ft 逐函数还原，与抓包逐位吻合）
1. partial = Map(原参数，如 {"cmd","table","field"} 或 {"sql"})，u = Mt(Ft(partial))（Ft=JSON、Mt=校验和函数）
2. URL seg = Mt(u)（对 u 这个字符串再算一次 Mt）
3. full map = partial + {"conn":pConnString(抓包实例 "cdr"), "date":u+"-"+Date.now(), "url":当前页面URL}
4. json = Ft(full)，base64 标准编码 → 对每个字符做"镜像变换"：A-Z↔(25-偏移对称翻转)、a-z 同、0-9 同 → 得 o，r=Σ变换后charCode
5. n=rand 3..8，u6=String(parseInt(r/n)).substring(0,6)，不足 6 位右侧补随机 A-Z
6. odbc_http = "S" + chr(n+97) + o[0:4] + u6 + o[4:]

## Mt(t) 校验和
n = len(t)（<1024 时 += Σ(127&ord)；≥1024 时前 512+后 512 个字符）再 XOR 5266，返回十进制字符串。
抓包验证：{"cmd":"findTable","table":"MCI_HD202609","field":""} → Mt=6937（=date 前缀），Mt("6937")=5199（=URL seg）。

## python 实现产物
/opt/artex/data/tasks/18/i2378/i2386_encoder.py（build(method, partial_map, url_page) → (path, body)，实测 401 鉴权拦）