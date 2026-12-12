# Apache 默认 403 错误页页脚：泄露源站精确版本 + 内部监听端口

> 归类：info-leak（低危，但常是「绕 CDN/WAF 直连源站」的起点）
> 严重度：low（情报价值远大于漏洞本身）

## 一句话结论

目录级 deny（`.htaccess` 或 vhost 里的 `Require all denied`）触发的 **Apache 默认 403 页**，页脚固定为：

```html
<address>Apache/2.4.52 (Ubuntu) Server at <target-host> Port 8080</address>
```

零凭据一次 GET 即回显三件事：① httpd **精确版本**（含发行版打包标记）；② `ServerName`；③ **源站实际监听端口**。
当站点前面挂着 Cloudflare 等 CDN 时，URL 上的 443 是 CDN 的，而 `Port 8080` 是 **CDN 之后源站的**——
这是「绕前置直连源站」的第一手线索，拿到的直连信道上 CDN/WAF 规则全部失效。

## 前置条件

- 目标站点存在一个被目录级 deny 的上传/临时目录。经验上 WordPress 的 `/wp-content/<plugin>_uploads/` 最常见（本实例为 `/wp-content/pn_uploads/`，其下还有 `userverify/` 子目录）。
- 无需任何账号 / Cookie / 会话，匿名即可。
- 若走本机或平台 mitm 代理，响应可能被改写 → 假阴性；优先 `--noproxy '*'` 直连。

## 步骤 1：探针（一条命中去定性）

```bash
T=https://<target>
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36'

curl -sS -k --noproxy '*' -A "$UA" -D hdr.txt -o body.bin \
  "$T/wp-content/<plugin>_uploads/userverify/1794492783_probe998.png"
```

实测响应：

```
HTTP/2 403
content-length: 279
server: cloudflare
cf-ray: <REDACTED>-FRA
```

body：

```html
<!DOCTYPE HTML PUBLIC "-//IETF//DTD HTML 2.0//EN">
<html><head><title>403 Forbidden</title></head><body>
<h1>Forbidden</h1><p>You don't have permission to access this resource.</p>
<hr><address>Apache/2.4.52 (Ubuntu) Server at <target-host> Port 8080</address>
</body></html>
```

> 注：本实例抓到的 body 中 `this resource.` 处实际显示为一个被替换过的异常短语——
> 属于中间层对响应体的字面替换（疑似敏感词改写），**不影响判据**：以 `content-length: 279` + `<address>` 行 +
> `Apache/x.y.z (发行版) ... Port N` 三点为准，不要因为正文措辞怪异就判阴性。

## 步骤 2：阴性对照（必须做，否则分不清 403 的成因）

```bash
# 2a) 换一个不存在的文件名
curl -sS -k --noproxy '*' -A "$UA" -o /dev/null -w '%{http_code} %{size_download}\n' \
  "$T/wp-content/<plugin>_uploads/userverify/doesnotexist998.png"
# 2b) 直接请求目录
curl -sS -k --noproxy '*' -A "$UA" -o /dev/null -w '%{http_code} %{size_download}\n' \
  "$T/wp-content/<plugin>_uploads/"
```

实测两者均返回 `403 / 279` 且页脚逐字相同 ⇒ **目录级 deny**（目录存在），不是「文件不存在」的 404，
也不是随机一次误报。这一点很关键：只有「任意文件名都 403」才证明目录存在且规则是 deny。

## 判据速查

| 观测 | 结论 |
|---|---|
| 403 + body 含 `<address>Apache/x.y.z (Ubuntu) Server at <host> Port <N>` | 命中：源站版本 + 内部端口泄露 |
| 换任意文件名/直接请求目录仍是同一份 403 同字节数 | 目录级 deny，探针有效（排除 404/偶发） |
| 响应头有 `server: cloudflare` / `cf-ray`，页脚却是 Apache + 端口 | 该端口是**回源**端口，不是公网端口（最有价值的情形） |
| 403 但 body 无 `<address>` 行 | 自定义 ErrorDocument 或 CDN 边缘自造 403，本条不成立 |
| 404 | 目录不存在，换路径 |

## 后续怎么用（这是本条真正的价值）

1. 记下 `Port N`（本例 8080）与 `ServerName`。
2. 解析域名拿源站候选 IP（历史 DNS、证书 SAN、第三方 FOFA/Shodan、邮件头等），逐个试：
   ```bash
   curl -sS --noproxy '*' -H 'Host: <target>' "http://<origin_ip>:8080/"
   curl -sS -k --noproxy '*' --resolve <target>:443:<origin_ip> "https://<target>/"
   ```
3. 直连成功后，之前被 CDN 挡掉的路径（上传目录遍历、api.php 系列未授权、后台弱口令面）全部重测一遍。
4. 版本 `2.4.52` 可对 CVE 清单做差分（2.4.52 之后的修复项逐条可达性验证），但**不要仅凭版本号主张可利用**。

## 失败时的常见原因

1. **`ServerTokens Prod` / `ServerTokens Min`**：页脚会退化成 `Apache` 或只剩 `Apache/2.4.52`，端口通常仍回显；此时版本仍可拿。
2. **自定义 `ErrorDocument 403`**：默认页被替换，页脚消失 → 本条不成立；改找其它默认页（`/icons/`、`/server-status` 的 403/404 页）。
3. **CDN 边缘自己生成 403**：`server: cloudflare` 且 body 是 CF 的块页（含 "Ray ID"），没有 `<address>` 行 → 换路径或先找源站。
4. **路径不存在**：返回 404 而非 403；用目录清单/常见 WP 插件上传目录多试几个。
5. **走了代理**：body 被改写（见上文注）或直接 502/000；关键请求用 `--noproxy '*'` 复核。

## 危害边界

- 仅泄露版本与端口，本身不构成入侵；但把「源站直连」这一信道交到攻击者手上，常直接改变后续所有测试的结论（前置 WAF 失效）。
- 复现时保持只读 GET、串行 ≥2s，勿对目录做枚举式爆破。