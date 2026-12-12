# nginx 静态直出 IIS web.config（vivi 万能站群 rewrite 规则泄露）

## 前置条件
- 目标为 nginx 前置、webroot 中遗留 IIS `web.config` 的站点（常见于老 ASP/IIS 业务迁到 Linux 前置站群的场景）。
- 可直连源站；本机有代理 / fake-ip 时必须 `--noproxy '*'`，多 A 记录用 `--resolve` 钉源站。
- 无需任何认证 / Cookie。

## 复现

```bash
curl -sk --noproxy '*' --resolve <TARGET>:443:<ORIGIN_IP> -D - "https://<TARGET>/web.config"
```

## 判据

1. `HTTP/1.1 200 OK`，`Content-Type: application/octet-stream`（或 `text/xml`），`Content-Length` 数百字节；
2. 正文首行 `<?xml version="1.0" encoding="UTF-8"?>`，含 `<configuration>` / `<system.webServer>` / `<rewrite>` / `<rules>`；
3. 若出现类似：
```xml
<rule name="vivi_wanneng" stopProcessing="true">
  <match url="^html/([^@]+)$" />
  <action type="Rewrite" url="index.php?{R:1}" appendQueryString="true" />
</rule>
```
即可判定为 vivi 万能站群 CMS 的 URL 重写规则（^html/([^@]+)$ 反代到 index.php），据此可推断同族 CMS 并针对前端 PHP 攻击面继续测试；
4. 阴性对照：请求不存在的 `/web.config.bak`、`/web.config.old`。返回 404 或 `200/0B`（应用层 tarpit）是常态；只有真实文件才会返回数百字节 XML 原文。

## 失败常见原因
| 现象 | 原因 / 处理 |
|---|---|
| 403 / 404 | nginx 已 `location ~ /\.` deny、或 WAF 拦截 |
| 200 但正文是站点首页 | try_files / catch-all 回落，不是真文件 |
| 200/0B 或约 20s 超时 | 应用层 tarpit 兜底，非 404；换 UA/Referer 或稍后重试 |
| 拿到代理页 | 未加 `--noproxy '*'` |
| 大小写/后缀变体 | 试 `/Web.config`、`/web.config.txt`、`/web.config~`，部分部署只漏一个 |

## 影响与定级
- 泄露 CMS 家族指纹与 rewrite 规则，为后续针对 vivi/PHP 前端的目录与参数枚举指路。
- 本例 web.config 不含连接串/口令，故影响限于配置泄露（low）；同类加固缺失的目标上 web.config 常含 `connectionString`、`machineKey`，届时可升级为数据库/凭据风险。