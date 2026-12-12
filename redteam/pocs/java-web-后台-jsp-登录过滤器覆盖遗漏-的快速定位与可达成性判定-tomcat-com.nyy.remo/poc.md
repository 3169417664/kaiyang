## 一、先分清两层鉴权
1. RPC 网关层：POST /<app>/Manager，body {"para":{},"beanName":"XxxManager","method":"yyy"}。
   - 无 Cookie 调任意 bean → 返回 {Status:false,Msg:'timeout'} 说明**网关鉴权有效**，不要花时间在 bean 枚举绕鉴权上。
   - 带合法会话同调用 → {"Status":true,...} 属正常，不是漏洞。
2. JSP 层：靠 Filter 逐个匹配 url-pattern。遗漏点表现为「无 Cookie 仍 200」。

## 二、定位遗漏（不要只看已知那一个）
```bash
B=http://<ip>/<App>; for p in main.jsp bmb_role_security.jsp <候选名>.jsp qr/<候选名>.jsp Uploader/doUpload.jsp WEB-INF/web.xml; do
  printf "%-28s " "$p"; curl -sk -m6 -o /dev/null -w "%{http_code} %{size_download}\n" -H "Host: <vhost>" "$B/$p"; done
```
- 302 → 受保护（对照组，用来证明不是全站无鉴权）
- 404 → 不存在 ／ 200 且非登录页 → **遗漏点候选**
- 常见遗漏命名：download*/excelDownLoad*/qr*Img*/export*/getQRCode*（导出、二维码、图表这类「无需登录也该能看」的功能最常被漏）

## 三、判断是否可升级（按此顺序收口，别跳步）
1. **参数类型**：传非数字/带引号看报错。
   `sid=1'`、`sid=1 and 1=1` 若抛 `java.lang.NumberFormatException: For input string: "..."` → 全程 Long.parseLong，**SQLi 与路径穿越同时不成立**（一次测试排除两类）。
2. **路径穿越**：追加 file/path/name/fileName/type/excel 等参数，对比导出文件 md5 是否变化（不变＝参数被忽略）。
3. **数据是否有价值**：换多个业务 id + 空值，比对 md5/大小；全同 → 空模板，数据价值≈0。OLE2 解析可用自写 ole2.py（见 references）。
4. **写点**：源码片段里若出现 `new File(filePath)` + 生成后读取下载，测并发（同 id 多请求 md5 是否互相污染）与模板名/目录参数是否可控；只认 sid 时无写点。
5. **落地是否可执行**：任何上传落到 OSS/CDN 域，GET 回来 `application/octet-stream` 且 body 是源码 = 不解析，**不是 webshell**；必须能在 Tomcat 上下文同路径访问到才算。

## 四、附带产出
非数字触发 500 时 Tomcat 默认错误页会回显 JSP 源码行号段（`19: parameter.put("sid", sid);`）与完整包栈（com.uhuo.*、XxxManager.java:381）——这是独立的实现泄露 finding，也是推断内部结构的优质线索。

## 五、坑
- 别把 /Manager 的 timeout 当绕过失败就放弃，那是另一层；本类漏洞价值在 JSP 层。
- 别宣称「可导出任意店铺数据」直到确认非空；空模板的越权读应降级为 medium 并写明数据量为 0。