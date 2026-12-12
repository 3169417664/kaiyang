# 充值水单上传：仅扩展名白名单 / 无内容校验 / 后端域原字节直读（无执行）

## 关键修正（老条目写错的一点）
`file_url` 返回的域名（如 target187.example.com）对 `/storage/*` 会回 SPA 外壳（200 text/html，index.html），**读不到文件**；真实可读面只有后端管理域 `https://target183.example.com/storage/...`（按后缀回 image/*，原字节直读）。其它会员域 target182.example.com/.shop 同 SPA 回落。

## 前置
- 任意自注册会员 JWT：POST /api/member/register（无验证码），或已有会员 token；无 token 上传 401。

## 判据
- 扩展名白名单仅 jpg/jpeg/png/gif（.svg/.php/.html 400「请上传图片格式的文件」），正文任意（HTML/PHP 均受理）→ 无内容校验。
- filename=../../../etc/x.png 仍被服务端重命名为 recharge_<ts>_<rand>.png → 无穿越。
- part Content-Type 被忽略：type=text/html 上传后回读仍是 image/jpeg（MIME 由后缀定）。
- 执行面：.jpg/index.php → 403 nginx Primary script unknown；.jpg;.php → 404 PHP-FPM File not found.；/index.php/storage/... /public/storage/... /uploads/... 均 404；storage 树内无 PHP → 不能拿 shell、不能注册会话。

## 用法
```
TOKEN=...; printf '<html><script>alert(1)</script></html>' > t.jpg
R=$(curl -s --noproxy '*' -H "Authorization: Bearer $TOKEN" -F 'file=@t.jpg;filename=t.jpg' https://TARGET/api/recharge/picture/upload)
# 取 file_url 的路径，改主机为后端域直读：
curl -s --noproxy '*' -D- "https://<backend-host>/storage/uploads/recharge/YYYYMM/DD/<name>.jpg"
```

## 价值/上限
任意内容落盘 + 后端域公网静态托管（伪造水单素材、内容投递、存储源站定位）。MIME 锁死 image/*，不能当 HTML 页面/存储型 XSS；不构成 RCE。

## 失败原因
- 401：token 缺失/过期；400「请上传图片格式的文件」：后缀不在白名单（预期）；回读 404：用了 file_url 原域名（SPA）或路径过期。