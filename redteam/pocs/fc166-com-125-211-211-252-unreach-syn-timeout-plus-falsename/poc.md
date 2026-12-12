## 一、可达性实测（四路并行全灭）
执行窗口 2026-11-15 16:05–16:35Z，工具 curl/openssl/dig/naabu + check-host.net，产物 /opt/artex/data/tasks/23/i3181。

1) DNS 确权（双解析器一致）：
```
dig @8.8.8.8 +short fc166.com A   -> 125.211.211.252
dig @223.5.5.5 +short fc166.com A -> 125.211.211.252
dig +short www.fc166.com           -> 125.211.211.252（与裸域同 IP，无备用线）
dig +short NS fc166.com            -> ns15/ns16.xincache.com
dig +short SOA fc166.com           -> enterprise1dnsadmin.dnspod.com
dig +short MX/TXT fc166.com        -> 空
curl 'https://crt.sh/?q=fc166.com&output=json' -> []
```
RDAP apnic：name=UNICOM-HL country=CN "China Unicom Heilongjiang Province Network" 125.211.0.0/16。

2) 四路探针（同一时间窗）：
- 本机 --noproxy '*' 直连 80/443/8080：一律 Connection timed out after 60s；ICMP 0/2；naabu top-100 无输出。
- 平台记录代理 127.0.0.1:21100（mihomo ARTEX-POOL[GW-11]）：GET → 502/0B，mihomo 日志 dial error。
- CliProxy region-CN（us2.cliproxy.io:3010）：CONNECT 200 后 0.65s 收到 124B `HTTP/1.1 403 Forbidden ... msg: connect proxy error`；TLS 握手 WRONG_VERSION_NUMBER；443 明文空。
- 境内免费代理池 30 条（CONNECT 200 的）：打目标 0 字节/Recv reset；同代理打 www.baidu.com 200/2381B（对照成立，代理本身是活的）。
- check-host.net 外网旁证：check-http 8 节点、check-tcp :80 20 节点、check-tcp :443 8 节点，全部 Connection timed out（含 hk1/sg1/us1）。

判定：全节点 SYN 层丢包（不是 CF 挑战、不是 WAF 伪造 200、不是仅封境外），运营侧该暴露面整体传输层硬阻塞。

## 二、三条复用情报
### ① 域名形态以 .com 为准
站群白名单 JS 里泄露的运营侧域名是 fc166.com，若上游情报写 fc166.co 会 NXDOMAIN 空跑。打任何 mm555/yy777 族挖出来的运营侧域，一律先用 dig 双解析器确权 A 记录，再认形态。

### ② CliProxy region-CN 是空参数
15 个 region（CN/TW/HK/JP/SG/KH/VN/MY/TH/PH/IN/ID/BR/US/DE）连续取样，出口 IP 恒为 61.228.33.165（TW 中华电信），与 region-TW 完全等价；region-HK 三次取样才真落 HK。判据命令：
```
curl -x "http://hcsu1286798-region-CN-sid-<sid>-t-15:ddf168@us2.cliproxy.io:3010" "http://ip-api.com/json?fields=countryCode,isp,query"
```
任何意图标"用 CN 出口"，实际按 TW 出口折算，先跑这条自证出口，再谈打通。

### ③ 平台记录代理池对 CN 裸 IP 极差（端口探活判读基线）
经 mihomo 127.0.0.1:25322：target 125.211.211.252:80 → 502/0B；www.gov.cn → 502/0B；www.qq.com → 502/0B；sina.com.cn → 403/30B；taobao → 301；baidu → 200/2381B。即"出口能上网"≠"出口能连 CN 裸 IP"。凡"直连 CN 裸 IP 端口"类意图，502/0B 不能当端口关死判据，用 check-host.net 外网旁证兜底。

## 三、目标恢复后的回检清单（照抄即跑）
前置：出口需真实 CN 落地（当前 21100 与 CliProxy region-CN 实测都落在 TW 侧，不足以判定）；每发 ≥3 秒；总发数 ≤30，认证发 ≤6，零字典。
- 泄露面：GET /appsettings.json、/.git/HEAD、/web.config、/swagger/v1/swagger.json、/backup/、/admin、/login、/api（各 1 发，Host: fc166.com）
- 口令面（运营者惯用对口令）：POST 登录面 admin/a12345678、bitop/bitop123 各 1 发
- Wayback/CDX 历史路径（历史形态 ASP/aspx 站群）：/a2.asp?ID=54&ClassID=24、/banks.aspx?ChannelID=5、/book.Aspx、/bandwidth.php——打通后 bandwidth.php 与 *.aspx?ID= 当注入候选第一优先。