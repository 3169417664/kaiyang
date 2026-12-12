# 判据（全封形态）

1) 指纹：TLS 证书 issuer `C=CA, O=宝塔面板, CN=宝塔面板`（自签），subject 常为 `CN=<面板安装时主机IP>`；HTTP 响应 `Server: nginx`、`Connection: keep-alive`，并带 `Set-Cookie: <32位hex>_ssl=`（前缀每台不同，是面板会话 cookie，不是 nginx 能产生的）。
2) 404 形态：正文 **146 字节、CRLF 换行** 的 nginx 404 模板（`<html>\r\n<head><title>404 Not Found</title></head>...`）；KB1650 的「面板自定义 404」是 **138B / LF**，两者必须用 `od -c` 区分。
3) 封死表现：`/`、`/login`、`/static/...`（vite 版 /static/vite/js/*、传统版 /static/js/*）、`/favicon.png`、`/tips`、`/code?t=1` **全部 404/146B**，连通长度随机路径一致。POST `/login` 空体也是 404/146（没有 JSON 层「用户名或密码不能为空」阳性对照 → 后端 JSON 面完全不可达）。
4) 排除项（实测无效，不要再堆）：Host 头矩阵（localhost/127.0.0.1/证书 CN IP/业务域名，40+ 个）；路径规范化 `//login`、`/./login`、`/%2flogin`、`/login%00`、`/login;/`、`/static/../login`、`/%2e/login`、大小写；`X-Forwarded-For: 127.0.0.1`；HTTP/1.0 无 Host；HTTP/2；传统 action 面 `/ajax?action=*`、`/config?action=*`、`/system?action=*`、`/files?action=*`、`/api?action=GetToken`、`/panel/public/get_public_config`、`/panel/overview/GetOverview`、`/init/login`、`/install`；约 130 条品牌派生入口字典。
5) cookie 前缀 ≠ md5(入口串)：三台前缀互不相同且与候选词的 md5 无一匹配，不能用它反推入口。

# 结论

没有入口串（`/www/server/panel/data/admin_path.pl`）就没有任何免登录面：口令面也**不可达**（POST /login 404），所以「宝塔图形验证码软限速」类打法在此形态下 0 次可提交。要进入只能先拿到入口串（本地文件读取 / 站内 SSRF 打 127.0.0.1:8899 / 运维泄露），否则应把预算转回业务应用本体。

# 附：同目标旁路探测结论

- 同主机 `888` 端口常是真 nginx 403/146B（deny all），不是面板。
- `3306/6379` 在三台均 closed/filtered，DSN 不能据此直连。
- 证书 SAN 里的历史 IP（如 64.64.235.166、94.103.4.168）可作面板来源/克隆线索，但现多在 8899 上不可达（TLS 000）。