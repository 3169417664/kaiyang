# 生产白名单扩大后的 /api/Wallet/upload 行为（2026-11-11 复测）

## 结论
- 生产扩展名白名单：png/jpg/jpeg/gif/bmp/webp **+ zip/rar/mp4/mp3**（与 dev 实例一致；旧记录"生产仅图片"已过时）
- 图片类：扩展名 + 图片解码校验双重生效
- zip/rar/mp4/mp3：**只校验后缀，零内容校验**（纯 HTML 正文、伪造 PK/RAR 头均可）
- 命名：/uploads/<yyyyMMdd>/<md5(内容)>.<ext>，零鉴权，公开托管于 image.st

## 完整矩阵（2026-11-11 02:00-02:03 CST，无 Cookie/Token）
| 输入 | 结果 |
|---|---|
| t1.png（70B 真 PNG） | 200 → /uploads/20261111/2cd8bde463f5d82aae0f0cec061d6b8f.png |
| a.svg（含 <script>alert(1)</script>） | 0 上传文件格式受限制 |
| PNG 正文 .svg | 0 上传文件格式受限制（后缀先判） |
| SVG/HTML 正文 .png | 0 上传文件不是有效的图片文件 |
| a.php / a.phtml / a.jpg.php / a.png.php / a.PHP | 0 上传文件格式受限制 |
| a.php.png（PHP 正文） | 0 上传文件不是有效的图片文件 |
| a.php.jpg（PNG 正文） | 200 → <md5>.jpg（取最后一段后缀，双扩展名无效） |
| a.PNG 大写 | 归一化小写（历史记录） |
| a.zip（PK 头伪 zip）/ real.zip（真 zip） | 200 → .zip |
| 纯 HTML 正文 .zip/.rar/.mp3/.mp4 | 全部 200，同一 md5 不同后缀 e4df27f898dc90b3b520bbc5e50e9d0f.<ext> |
| 7z/pdf/txt/json/js/docx/svgz/html/htm/svg/svgz | 0 上传文件格式受限制 |
| PNG+HTML 多语言 .png / GIF89a+HTML .gif | 200，回读 image/png、image/gif（按图片渲染） |
| POST 字段 name/filename/filename* 改写后缀 | 无效，仍按上传文件名后缀 |
| 路径拼接绕过 /x.png/index.html、%00.html、/x.zip/x.html | 404 / 400 / 404 |

## 回读头（image.st，匿名）
- 图片：200 image/png|jpeg|gif，Content-Length 一致，md5 一致，ACAO:*，Cache-Control max-age=2592000
- zip/rar/mp4/mp3：200 对应 MIME，**无 Content-Disposition、无 X-Content-Type-Options**，Strict-Transport-Security、Accept-Ranges
- api.st 域同路径 /uploads/... 一律 404（文件只在 image.st 提供，跨主机/跨源）

## 判定
- 存储型 XSS（.svg/.html inline）：否
- 命令执行（.php/.phtml 解析）：否
- 可利用面：官方域名匿名托管任意字节（容器后缀），可用于恶意压缩包/钓鱼附件/载荷暂存分发；若未来出现可改写 Content-Type 的 serving 面则升级为存储型 XSS