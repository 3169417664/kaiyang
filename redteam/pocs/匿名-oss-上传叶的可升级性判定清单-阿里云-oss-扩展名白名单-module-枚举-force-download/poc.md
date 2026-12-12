# 匿名对象存储上传的可升级性判定

适用：匿名 multipart 上传返回 OSS/S3 公网 URL，服务端用自己的云凭据写入私有桶。

## 判定矩阵（任一为真才可能升级）
- 能否写入可执行扩展名（php/jsp/aspx/html/svg/js/apk/zip）？→ 本目标全部 500 非合理文件类型。
- 对象是否内联渲染（无 Content-Disposition: attachment / 无 x-oss-force-download）？→ 本目标恒为 attachment。
- 能否用 ?response-content-type=text/html&response-content-disposition=inline 覆盖响应头？→ 本目标 400（需签名）。
- 是否存在自定义域名/CNAME 指向该桶并以 HTML 内联服务？→ 未发现。
- 对象 key 是否可控（name/uid/路径穿越参与 key、分块合并）？→ 本目标 name/uid 被忽略、分块不合并、服务端按内容哈希去重。
- 能否覆盖既有 key / 借 md5 去重返回他人文件 URL？→ 否，雪花键 + 内容哈希去重，客户端 md5 不参与。
- 是否有 signature/download/list 等可匿名叶？→ 本目标全部 401。
- 桶是否可列举/可匿名写？→ LIST 403。

## 结论口径
当以上全部封闭时，该洞的真实影响是：匿名向运营方桶写入任意图片/视频（可含 KYC/安装包目录）+ 对象公网可读 =
存储滥用、审核队列污染、可信域名托管；不构成存储型 XSS，不构成命令执行/后台/数据库权限。

## 实测目标
ytlaiqqb.mtmfxyme.wang /wallet/attach/tourists/upload（及 /MaILucV5CZ 前缀），桶 pd17jh。
模块白名单：service/realName/other/avatar/apk；扩展名白名单：png/jpg/gif/bmp/mp4。