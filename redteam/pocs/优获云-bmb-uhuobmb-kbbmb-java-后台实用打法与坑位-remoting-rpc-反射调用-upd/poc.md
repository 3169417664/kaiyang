## 适用
Java/Tomcat 的 com.nyy.Remoting 风格后台（前端 remotebase.js 把 {para,beanName,method} POST 到 /<App>/Manager）。判据：页面源码出现 `com.nyy.Remoting("Bean","method",{...})` 且 POST Manager 返回 {"Status":..,"Msg":..,"Data":..}。

## 关键口径
- 必须同时带 `Content-Type: application/json;charset=UTF-8` 与 `X-Requested-With: XMLHttpRequest`，否则返回"参数异常"（易误判成未授权）。
- bean 名白名单：UhuoBmb 直接用页面里的类名（UserShopManager/MenuManager/ParamManager/ShopManager）；KbBmb 必须加前缀 `kb.`（kb.UserShopManager / kb.ParamManager / kb.CashManager）。假的 bean 返回**空响应体**，方法不存在返回 {"Status":false,"Msg":"系统繁忙，请稍后重试"}——用这个差异枚举白名单。
- SLB 双节点：约半数请求返回 000 或 {"Msg":"timeout"}（会话不共享），脚本必须重试（循环到非 000/200）。
- 直接对源站 IP 打、用 Host 头切 vhost：Host: shop.icaipu.cn 会被 WAF 拦某些路径，切 Host: 127.0.0.1 可 200。

## 三条实用漏洞点
1. 弱口令：/UhuoBmb/Manager beanName=BmbLoginManager method=checkUser {"user":"admin","password":"12345678"}；/KbBmb/Manager beanName=kb.KbBmbLoginManager。
2. 任意改密（无旧密码）：kb.UserShopManager.updPassword2 {uid,newupass} → success；改完用 UhuoBmb checkUser 验证。对比 UhuoBmb updatePass(uid,upass,newupass) 会校验旧密码。
3. IDOR：/KbBmb/excelDownLoad.jsp?sid=X、excelDownLoadTable.jsp?sid=X 不校验会话归属可导任意店；kb.ParamManager.saveShopInfo 只信 body 里的 sid 可跨店写。

## 拿不到 shell 的坑（本项目实测）
- 应用内 /UhuoBmb/Uploader/、changeSize.jsp 未部署 → 404。
- 真正的图片上传 upload.icaipu.cn/Uploader/doUpload.jsp?imageType=X&sid=Y 无需认证、不限扩展名，但落点 img.icaipu.cn/imglib/... 是阿里云 OSS（x-oss-*），JSP 原样回显不执行。
- Excel 上传（excelUpLoad.jsp / kb_table_excel_upload.jsp / excelUpLoadELM.jsp）可控制 filename 含 ../../ 与 .jsp，但只在内存用 POI 解析，不落 web 目录（上传后探测路径全 404）。
- upload.icaipu.cn 的 Tomcat /manager/html 是 401（可小字典试，本次 7 组默认口令未中），PUT disabled。
- 无 Shiro；bean 白名单无文件/命令类。