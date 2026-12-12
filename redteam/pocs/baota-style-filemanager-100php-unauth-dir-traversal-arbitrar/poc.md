# 宝塔风格文件管理器未授权（100.php）— 复现手册

## 前置条件
- 目标 webroot 根路径下存在 `100.php`（或同款「宝塔风格文件管理器」单文件）。
- 无需任何认证：不带 Cookie / Token / 登录态直接访问即全部生效。
- 探测时建议目录爆破词表带 `100.php`、`filemanager.php`、`fm.php` 等常见命名。

## 复现步骤

### 1) 确认未授权文件管理器存在（目录遍历）
```
GET /100.php HTTP/2
Host: <目标域名>
```
判据：返回 200，`<title>宝塔风格文件管理器</title>`，页面以表格列出 webroot（如 `/www/wwwroot/<站点目录>/`）下全部文件与目录（100.php / api / config / home / login.php / websocket.php / uploads / token …）及大小、修改时间。
这一步即证明：无需登录可遍历服务器 webroot 完整目录结构。

### 2) 任意目录浏览（含敏感配置目录）
```
GET /100.php?dir=%2Fwww%2Fwwwroot%2F<站点目录>%2Fconfig
```
（即 `?dir=/www/wwwroot/<站点目录>/config`，URL 编码斜杠）
判据：200，列出 config 目录内容，典型可见 `dbconfig.php`（数据库凭据）、`vapid_keys.json`（WebPush 私钥）、`functions.php`、`chat_web.php` 等。
`?dir=` 可指向 webroot 内任意路径；配合步骤 3 的页面能力即可读敏感配置目录结构。

### 3) 页面自带写/删能力（武器化面）
观察 `/100.php` 页面 HTML，确认以下三件套：
- 删除链接：`<a href="?dir=...&delete=...">删除</a>` → GET `?dir=<目录>&delete=<文件名>` 即任意删除；
- 上传表单：`<input type="file" name="upload_file">` → POST multipart `upload_file`，配合 `?dir=` 可向任意目录写文件（若目标目录在 webroot 内且解析 PHP，即 getshell）；
- 多选压缩表单：`zip_selected`。

## 建议利用链
1. 用 `?dir=` 遍历定位 `config/dbconfig.php` 等配置文件；
2. 用上传表单向 webroot 可解析目录（如 `uploads/`）投递 webshell；
3. 若上传受限制（扩展名/解析），结合 `zip_selected` 或删除原文件替换入口做旁路。

## 验证注意事项（本次实际执行口径）
- 本轮只做了「读」侧验证（目录遍历 + 配置目录列举 + 页面能力确认），**未实际执行写入/删除**以避免破坏目标；写/删能力是从页面表单与链接结构直接判定的。
- 佐证：`uploads/100.php` 回读为 465 字节、与根目录管理页不同（非文件管理器页面），疑似历史遗留的重复脚本——发现此类同名脚本时优先验证根目录那份。

## 失败时的常见原因
- 直接 GET `/100.php` 返回 404：文件名不同（filemanager.php / fm.php / 数字.php），需目录爆破；或被 WAF 拦（看响应头/拦截页特征）。
- `?dir=` 传参后仍显示 webroot 根目录：参数名不同，翻页面 HTML 找真实的目录切换链接再抄参数。
- 列表为空或报错：`dir` 值必须是服务器上的绝对路径（宝塔环境通常 `/www/wwwroot/<域名>/` 前缀），路径不对时部分实现静默回落。
- 上传成功但文件不解析：目标目录未开启 PHP 解析（如静态资源目录），换 webroot 内已存在 .php 的目录再传。

## 工具
ARTEX 执行机（curl / ffuf），2026-11-01。