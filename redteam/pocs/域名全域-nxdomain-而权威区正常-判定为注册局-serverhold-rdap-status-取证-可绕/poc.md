# 域名全域 NXDOMAIN → 判定是否为注册局 serverHold

场景：活动/钓鱼落地页域名的链接对任何外部收件人都打不开。要让结论站得住，
必须证明「服务面活着、区域数据正确、只有注册局这一层断了」。

## 0. 前置

```bash
# 本机若挂 fake-ip 型代理，curl 全部加 --noproxy '*'，否则结论全错
# 本机 UDP/53 不通时用 dig @1.1.1.1 / DoH，不要用系统解析器
DOM=bancapersonas.xyz   # 换成目标域
```

## 1. 三处递归取证（应全部 NXDOMAIN）

```bash
dig +short @1.1.1.1 $DOM A ; dig @1.1.1.1 $DOM A | sed -n '/status:/p;/AUTHORITY SECTION/,+3p'
dig +short @8.8.8.8 $DOM A ; dig @8.8.8.8 $DOM A | sed -n '/status:/p;/AUTHORITY SECTION/,+3p'
curl -s --noproxy '*' -H 'accept: application/dns-json' \
  "https://1.1.1.1/dns-query?name=$DOM&type=A"
```

判据：`status: NXDOMAIN`、ANSWER 为空、AUTHORITY SECTION 是 **TLD 的 SOA**
（如 `xyz. SOA ns0.centralnic.net`）= TLD 层就没有该域的委派。

```bash
# 可选加强：+trace 看到 TLD 权威只回 TLD SOA、没有 NS delegation
dig +trace $DOM A
```

## 2. 反向对照：权威区是否其实正确（关键一步）

```bash
dig @ns1.dnsowl.com $DOM A
dig @ns2.dnsowl.com www.$DOM A
```

若返回 `NOERROR` + `flags: qr aa` + 正确的 ANSWER（本例 154.222.21.75）：
区数据没问题，故障在注册局 -> 不要再改 DNS 记录。

## 3. RDAP 定性（区分 serverHold / clientHold / 新注册宽限）

按 TLD 选 RDAP 基址（.xyz = rdap.centralnic.com）：

```bash
curl -sS --noproxy '*' -H 'accept: application/rdap+json' \
  "https://rdap.centralnic.com/xyz/domain/$DOM"
```

命中形态（HTTP 200 且是正式响应，不是 404）：

```json
{"objectClassName":"domain","ldhName":"BANCAPERSONAS.XYZ",
 "status":["server hold","server transfer prohibited",
           "client transfer prohibited","add period"],
 "events":[{"eventAction":"registration","eventDate":"2026-11-11T22:39:42Z"},
           {"eventAction":"last changed","eventDate":"2026-11-13T16:34:22Z"}],
 "entities":[{"roles":["registrar"],"vcardArray":[... "NameSilo, LLC" ...]}]}
```

判读：

| status | 含义 | 处置 |
|---|---|---|
| `server hold` | **注册局**挂起，全程不签发 delegation | 找注册商验证注册邮箱/开 case |
| `client hold` | **注册商**挂起（欠费/滥用/未验证） | 注册商面板自行解除 |
| `add period` | 新注册宽限，尚未出委派 | 与 hold 共存时以 hold 为准，需人工催 |

## 4. 服务面复核（证明只是解析断了）

```bash
curl -sk --noproxy '*' -D - -o page.html https://<权威回显的 IP>/
openssl s_client -connect <IP>:443 -servername $DOM </dev/null 2>/dev/null | openssl x509 -noout -subject -dates
```

本例：HTTP 200、5655 字节、`<title>... Acceso a tu cuenta</title>`、证书 CN = 目标域（LE，次年到
期）。说明站点与证书都在，只有域名入口不可达 —— 可临时把裸 IP 写进邮件（浏览器必报证书名不匹配，
需对收件人说明）。

## 5. 常见误判

- 权威查着正常就宣布「域名没问题」：delegation 由注册局签发，与权威内容无关。
- 用本地 DNS/系统解析器：本地缓存、fake-ip、企业 DNS 会把 NXDOMAIN 变成解析成功或反之。
- 把 `add period` 当成全部原因：新注册域一旦同时带 `server hold`，宽限期过了也不会好。
- 只看页面能开就认为链路正常：本例域名侧全断，页面只是经 IP 可开。

## 6. 修复动作

serverHold 只能由注册局解除，注册商需转开 case（常见诱因：注册人邮箱未验证、滥用投诉、
欠费、新注册人工审核）。解除后 TLD 会重新出现 NS delegation，恢复生效通常数分钟至数小时，
期间保持权威区不变即可。