# CMS 上传目录 manifest.json 未授权文件清单泄露 — 复现手册

## 原理
管理端"上传管理"类功能生成的清单文件（manifest.json，格式 {"ok":[文件名...],"fail":[]}）
被直接静态托管在上传目录 web 根下（Express/Node 风格静态服务，响应带 last-modified/etag），
未做任何鉴权，匿名可读。清单与磁盘文件一一对应，泄露全部文件名与上传时间线。

## 前置条件
- 无需账号 / Cookie / Authorization / 自定义头，任意公网客户端即可
- 前提判定：站点存在静态托管的上传目录（常见前缀 /uploads/original/、/uploads/、/static/uploads/）

## 复现步骤

### 1. 拉取清单
curl -sk -i "https://<host>/uploads/original/manifest.json"

命中判据：
- HTTP 200，content-type: application/json; charset=UTF-8
- 响应体形如 {"ok":["favicon.ico","public_img_logo.xxxx.png",...],"fail":[]}
- last-modified / etag 为源站时间（实测样本 last-modified: Wed, 23 Sep 2026 00:50:03 GMT）

若 404，依次试变体路径：/uploads/manifest.json、/uploads/original/filelist.json、
/uploads/original/files.json（实测这些变体均 404 —— 说明泄露仅来自单一静态清单文件，
不存在目录浏览或其它清单入口）

### 2. 验证清单文件真实存在（证明不是历史残留）
curl -sk -o /dev/null -w "%{http_code} %{size_download} %{content_type}" \
  "https://<host>/uploads/original/<清单中任一文件名>"
判据：200 + 真实文件类型（实测抽样 4 个均 200 且为真实图片 image/png / image/jpeg）

### 3. 对照组（排除两类假象，必做）
a) 排除"目录浏览"假象：
   curl -sk -i "https://<host>/uploads/original/"
   → 404（如 Express 风格 "Cannot GET /uploads/original/"）即目录本身不可列，
     泄露仅来自 manifest.json 而非目录索引
b) 排除"CDN 缓存残留"假象：
   curl -sk -I "https://<host>/uploads/original/manifest.json?x=<随机串>"
   → 200 且 cf-cache-status: DYNAMIC 即源站实时返回，非 CDN 旧缓存

## 事后定性（决定严重度，实测方法）
1) 解析清单：统计 total_ok/fail、扩展名分布；重点找非图片文件
   （.zip/.bak/.sql/.log/.env/.html/.js —— 存在即升级严重度，可能是备份/配置泄露）
2) 时间戳文件名（如 img_cms_*_<13位毫秒时间戳>.<ext>）可还原运营上传时间线，
   且此类后台上传文件可匿名逐个下载
3) 探测是否有可联动的写入面：对上传接口做无凭据 POST/GET 探测，
   若返回 401 {"error":"Unauthorized"} 即上传通道仍需管理员 token，
   该泄露无法派生写入/执行能力 → 维持 info-leak 低危
4) 若无既有立足点（WebShell/凭据）可组合利用，按低危收线

## 常见失败原因
- 路径前缀不对：不同部署可能挂在 /uploads/、/public/uploads/ 等前缀下，先用目录爆破确认
- CDN 缓存了旧版清单：加随机 query 参数看 cf-cache-status 是否 DYNAMIC
- 目录可列但没有 manifest.json：那是目录浏览问题，另立条目，不要混用本条判据

## 修复建议
- 移除或鉴权保护 manifest.json（疑似由管理端"上传管理"功能生成，应仅限后台访问）
- 网关层 location ~* manifest\.json$ { deny all; } 或将清单移出 web 根
- 长期：文件清单改为后端接口按需返回并强制鉴权

## 证伪条件
若后续在 uploads 任意子目录发现非图片文件（备份/压缩包/可执行）出现在清单中，
或持 admin token 后发现该清单接口可被滥用触发目录遍历/路径注入，
则"无可利用性"结论作废，恢复利用流程。