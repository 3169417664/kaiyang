## 判据
1) 指纹：`GET /static/js/index.js` → 200 且正文首行 `// bt.pub.check_install(...)`；`/static/js/{public,config,soft}.js` 均可读；`last-modified` 可推断面板安装/升级时间。
2) 闸门识别：非静态路径返回 138B 且行尾为 LF 的 404（面板自定义页）；nginx 原生 404 为 146B 且 CRLF。两者必须区分，否则会误判「目录不存在」为「被拦」。
3) 静态穿越：`/static../`、`/static//../`、`%2e%2e`、`.%2e`、`..%2f`、`....//` 等 8 种全部无效（404/400）；不要继续堆变体。
4) 登录流：`/login`、`/verify`、`/get_qr_code`、`/ajax?action=CheckLogin`、`/config?action=get_settings2`、`/api?action=GetToken` 全部 404/138B → 无免入口白名单。
5) 旁路：888 端口 Host 取 IP/127.0.0.1/localhost/业务域名，`/pma/`、`/phpmyadmin/` 全 404；XFF/X-Real-IP/Forwarded=127.0.0.1 无效。
6) 版本：11.x 无未授权 CVE；CVE-2025-12914（≤11.2.x）需已登录或 API AccessKey。

## 结论
纯静态资源泄露只能确认「主机装有宝塔面板、面板管理整台主机」。在没有安全入口（/www/server/panel/data/admin_path.pl 的 8 位随机串）或 API Key 时，不存在未授权进入面板/文件管理/数据库的路径，应把精力转回业务应用本身。

## 可复用命令
```bash
B=https://IP:PORT
curl -sk "$B/static/js/index.js" | head -3
curl -sk -o /dev/null -w '%{http_code} %{size_download}\n' "$B/login"
for p in /static../data/admin_path.pl /static//..//../data/admin_path.pl /static/%2e%2e/%2e%2e/data/admin_path.pl; do
  curl -sk -o /dev/null -w "$p %{http_code} %{size_download}\n" "$B$p"; sleep 2; done
```