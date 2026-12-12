## 源码执行序（JeecgBoot v3.9.3 CommonController.view()）
1. imgPath = extractPathFromPattern(request)
2. imgPath = imgPath.replace("..","").replace("../","")   ← **删除在校验之前**
3. SsrfFileTypeFilter.checkDownloadFileType(imgPath)      ← 白名单校验
4. filePath = uploadpath + File.separator + imgPath
5. if(!file.exists()){ response.setStatus(404); return; }   ← 无响应体
6. 存在则 Content-Type: application/force-download + Content-Disposition: attachment;fileName=... 流式回吐

## 为什么 `....//` 不是穿越
`....//`×5 --(nginx merge_slashes)--> `..../`×5 --(replace("..","") 从左删)--> 残留 `/////`
回显的 `/////etc/passwd` 是**字符串替换产物**，不是文件系统路径。
更硬的反证：`/etc/passwd` 无扩展名 → getFileTypeBySuffix 取 lastIndexOf(".")+1=0 → 整串当后缀 → 必然进「非法文件类型」分支，走不到 file.exists()。若真解析成功（/etc/passwd 必然存在），绝不可能回这个文案。
∴ uploadpath 前缀始终在，无法跳出 upload 目录。

## 实测白名单边界（判据）
- 放行 = HTTP 404 + `Content-Length: 0` + `Vary: Origin / Access-Control-Request-Method / Access-Control-Request-Headers`（后三条即 Spring CorsFilter 指纹，证明已到 handler 而非 nginx 兜底）
- 拒绝 = HTTP 200 + `Content-Type: application/json` + 126B + `Content-Disposition: inline;filename=f.txt`，body `{"code":404,"message":"下载失败，存在非法文件类型：<suffix>"}`

放行(实测)：txt zip pdf docx xlsx png jpg csv md tar svg
拒绝(实测)：yml yaml json sql bak old swp env sh conf cnf gz bash_history jar properties log xml
源码白名单全集：jpg jpeg png gif bmp svg ico heic txt doc docx pdf csv md mp4 avi mov wmv mp3 wav xls xlsx zip rar 7z tar apk wgt ppt pptx

## 利用结论
- 文件存在性 oracle 成立：`放行后缀 + 文件存在 → 回内容`，`不存在 → 404/CL:0`。
- 但可读范围**仅限 upload 目录内、后缀属上述 13+ 类**的文件。application.yml / *.json / *.properties / *.env / *.sh / *.log / *.xml / *.jar 全被拒 → **「读 config 取 DB/Redis/AK」结构性不通，不要在这条路上继续投预算**。
- 默认配置（源码仓库 app-dev.yml，非生产值）：`uploadType: local`、`jeecg.path.upload: /opt/upFiles`、`jeecg.path.webapp: /opt/webapp`。生产实际 uploadpath 必须从别的面拿（如 MyBatis 异常回显、/druid 监控、actuator）。

## 同族 anon 路由（ShiroConfig 83 条）
- `/sys/common/pdf/**` anon → /pdf/pdfPreviewIframe 回 200/994B Jeecg 出厂模板，无目标特有信息。
- `/generic/**` anon → 实测回 Jeecg 全局 404 JSON（NoHandlerFoundException），非独立文件服务面。
- `/sys/common/view/**`、`/sys/common/download/**` 源码中已注释掉，不可用。
- 同清单未评估：`/druid/**`、`/openapi/call/**`、`/swagger**/**`、`/webjars/**`、`/v3/**`、`/sys/annountCement/show/**`。其中 `/druid/**` 若监控页开启，价值远高于本面。