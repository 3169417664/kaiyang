# 明文 APK 下载链 + 下载域证书失效 → 链路中间人替换官方下载页（供应链投毒）

对象：品牌官网首页「Android 下载」按钮 → 独立下载域 `<DLD>`（本例 theblockbeats.info / download.theblockbeats.info，nginx 1.18.0）。

## 0. 前置条件（三条同时满足）
1. 官网首页存在指向下载域的**明文 http://** 链接（APK 落地页或 APK 直链）；
2. 官网响应头**无 Strict-Transport-Security**（浏览器不会自动 upgrade 该链接）；
3. 下载域 HTTPS 不可信：证书过期 / CN 与 SAN 均不含该主机名（客户端必然报错，用户只能走明文）。
4. 验证者处于用户到目标的链路中间（公共 Wi-Fi、恶意 AP、可劫持的 ISP/DNS）。无需任何账号、无需目标侧写权限。

## 1. 取证：明文入口 + 无 HSTS
```bash
curl --noproxy '*' -sS -D h.txt -o home.html https://www.theblockbeats.info/
grep -i 'strict-transport-security' h.txt          # 期望：无输出
grep -oE 'https?://[a-zA-Z0-9.-]+/[^"]*' home.html | grep '^http://'
# 期望命中：http://download.theblockbeats.info/akys
# HTML 上下文：<a data-ga-name="home-Android-down-button"
#              href="http://download.theblockbeats.info/akys" target="_blank">
```

## 2. 取证：下载域 TLS 不可信
```bash
echo | openssl s_client -connect download.theblockbeats.info:443 \
       -servername download.theblockbeats.info 2>/dev/null \
  | openssl x509 -noout -subject -dates -ext subjectAltName
```
实测输出（2026-11-18）：
```
subject=CN=app-fir-im.rinlink.com
notBefore=Jun  5 00:00:00 2024 GMT
notAfter =Sep  3 23:59:59 2024 GMT     # 已过期
X509v3 Subject Alternative Name:
    DNS:app-fir-im.rinlink.com         # 不含下载域
```

## 3. 取证：HTTPS 必然失败、明文直接 200
```bash
curl --noproxy '*' -sS -v https://download.theblockbeats.info/akys
#   curl: (60) SSL: no alternative certificate subject name matches
#   target hostname 'download.theblockbeats.info'

curl --noproxy '*' -D - http://download.theblockbeats.info/akys | head -12
#   HTTP/1.1 200 OK
#   Server: nginx/1.18.0 (Ubuntu)
#   Content-Length: 56261
#   无 Location / 无跳转 HTTPS / 无 WAF
```

## 4. 本地可替换性演示（只走回环，不碰真实流量）
```bash
# 造一个验证者页面
mkdir -p /tmp/mitm-demo && printf '<h1>MITM-DEMO-MARKER-2076</h1>\n' > /tmp/mitm-demo/index.html
cd /tmp/mitm-demo && python -m http.server 18080 --bind 127.0.0.1 &

# 把品牌下载域指向本地
curl --connect-to download.theblockbeats.info:80:127.0.0.1:18080 \
     http://download.theblockbeats.info/akys
```
回显：`HTTP/1.0 200 OK` + `MITM-DEMO-MARKER-2076`。
地址栏仍显示品牌下载域、无证书告警 ⇒ 链路中间人可把整个下载页换成任意内容。

## 5. 为什么这直接等于可投递恶意 APK
- 该下载域返回的是分发平台（Pgyer / FIR 类）落地页，模板内以 `{{app.install_url}}` / `FIR.install(<id>)` 决定后续的安装动作；
- 替换 HTML 即替换「安装目标」——用户点「安装」拿到的就是攻击者的 APK；
- 部分站点存在第三方分发配置接口（本例 `https://download.appmeta.cn/akys?referer=<下载域>`，匿名可读），返回
  `name / download_domain / download_domain_https_ready / release 版本 / fsize`，且**无 checksum 字段**，
  侧面说明链路与制品完整性都不设防；注意 `download_domain_https_ready=true` 是配置声明，不代表证书真的可用（本例实测已过期）。

## 6. 边界（别放大结论）
- 本例 www / m 页面自身无 `http://` 子资源，**不能**借明文下载链向品牌页注入 JS；
- 影响面限于「点 Android 下载的用户」在链路中间被替换 → 会话劫持/开放重定向两条路在本目标上不成立，实际是供应链投毒面；
- 生产化利用需真实中间人位置（恶意热点、AP、DNS 欺骗、上游劫持），单机验证只能用 `--connect-to` 做等价性演示。

## 7. 常见失败原因
| 现象 | 判定 |
|---|---|
| 下载域 80 端口 301/308 → https | 明文劫持面消失，本条不成立 |
| 下载域证书有效且 SAN 覆盖主机名 | 需配合 DNS 劫持 + 有效证书，不能靠证书失效白拿 |
| 主站下发 HSTS（含 includeSubDomains） | 浏览器自动升级，本条不成立 |
| APK/落地页有签名 pinning 或 sha256 校验 | 替换后安装失败，需另找绕过 |
| 只是外链指向 https 但证书错 | 用户会看到全页证书警告，实际点击率低，结论降为 low |