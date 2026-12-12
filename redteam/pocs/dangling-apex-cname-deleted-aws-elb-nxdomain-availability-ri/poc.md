# 悬空 DNS：apex CNAME 指向已删除的 AWS ALB 名

**样例目标（实测）**：tradeglm.com —— registrar Name.com，2019 年持有、clientTransferProhibited；
apex CNAME = `btcc-web-cn-1963277496.ap-east-1.elb.amazonaws.com`，该名全域 NXDOMAIN ⇒ 整域完全不可解析。
只读、零凭据、纯被动，不向目标发包、不改 DNS。

## 0 前置
- 任意公网 DNS 出口；`dig 9.x` + `curl` 足够。
- 本机挂系统代理 / TUN / fake-ip（Clash、v2ray）时：`curl` 一律加 `--noproxy '*'`，`dig` 一律显式 `@1.1.1.1` / `@8.8.8.8`，否则会被本机假解析污染出假阳性。
- 目标域被 ISP 按域名拦截不影响 DNS 侧取证。

## 1 看 apex / 子域是不是 CNAME
```bash
D=<品牌域>
dig @8.8.8.8 $D A +noall +comments +answer
```
期望：ANSWER 只有一行 CNAME、**没有 A 行**，header `status: NXDOMAIN`。

样例回显：
```
;; ->>HEADER<<- opcode: QUERY, status: NXDOMAIN
;; ANSWER SECTION:
tradeglm.com. 300 IN CNAME btcc-web-cn-1963277496.ap-east-1.elb.amazonaws.com.
;; AUTHORITY SECTION:
ap-east-1.elb.amazonaws.com. 900 IN SOA ns-827.awsdns-39.net. awsdns-hostmaster.amazon.com. 1 7200 900 1209600 86400
```
注意 AUTHORITY 是谁的 SOA：这里是 `ap-east-1.elb.amazonaws.com`，说明「父区记录在、CNAME 目标不存在」，**不是**注册局 hold/停靠。

## 2 直接查 CNAME 目标
```bash
E=btcc-web-cn-1963277496.ap-east-1.elb.amazonaws.com
dig @8.8.8.8 $E A +noall +comments +answer
```
`status: NXDOMAIN` + 同一个 ELB 托管区 SOA ⇒ 该 ALB 已删除/改名。AWS 的 ELB 名前缀由 AWS 分配，删除后不会重新分配给他人。

## 3 交叉复核（排除本地递归与负缓存）
```bash
for r in 8.8.8.8 1.1.1.1 223.5.5.5 119.29.29.29; do
  dig +time=6 +tries=2 @$r $E A +noall +comments +answer; echo "---"; done
curl -s --noproxy '*' "https://dns.google/resolve?name=$E&type=A"    # 期望 "Status":3
# 再直问该域权威 NS（绕过所有递归）
NS=$(dig +short NS $D @1.1.1.1 | head -1); dig @$NS $D A +noall +comments +answer   # 只回 CNAME、无 A
```
样例 DoH 回显：`{"Status":3,...,"Comment":"Response from 205.251.199.225."}`。
AliDNS / DNSPod / 1.1.1.1 / 该域权威 NS（本例 ns1fkl.name.com）结论一致。

## 4 阳性对照（关键一步）
没有对照就无法区分「目标资源不存在」和「我的解析器坏了 / 该区被封」。
```bash
dig @8.8.8.8 btcc-web-oversea-2048716815.ap-east-1.elb.amazonaws.com A +noall +answer
dig @8.8.8.8 btccprd-spottrade-alb-898648904.ap-southeast-1.elb.amazonaws.com A +noall +answer
```
样例：前者 43.198.155.106 / 16.163.247.56 / 95.41.55.37；后者 47.130.79.198 / 54.169.250.187
⇒ 本机 DNS 与 `ap-east-1` / `ap-southeast-1` 的 ELB 托管区都正常 ⇒ NXDOMAIN 是目标 ALB 自身已消失。

## 5 历史 IP 是否已回收（定「资源已回收」而非「暂时不通」）
被动 DNS 取该 ELB 历史 A（本次为 18.162.196.18），再打 TLS 看当前归属：
```bash
echo | openssl s_client -connect 18.162.196.18:443 \
  -servername $E 2>/dev/null | openssl x509 -noout -subject -issuer -dates
```
样例：`subject=CN=*.ebrevia.com` / `issuer=C=US,O=Amazon,CN=Amazon RSA 2048 M01` / `notBefore=Jan 16 00:00:00 2026 GMT`
⇒ 该 IP 已重新分配给其他 AWS 租户，**不能**再作为回连入口（拿历史 IP 硬打只会命中别人的站）。

## 6 被动 DNS 历史（证明它曾经承载什么）
```bash
curl -s --noproxy '*' "https://api.mnemonic.no/pdns/v3/$E"
```
样例：2021-10 ~ 2023-07 存活，最后一条记录 2023-07-26 是另一个品牌域 `kline.<...>.cn` → 该 ALB 的 CNAME，
说明这条 ALB 历史上是多品牌入口之一，删除后引用没被清理。

## 判据表
| 观察 | 结论 |
|---|---|
| 父区有 CNAME 行 + 目标 NXDOMAIN（多解析器 + DoH 一致） | 悬空引用成立 |
| 同区同命名规律的其他 ELB 正常回 A | 排除解析器/网络故障，是目标资源自身不存在 |
| 历史 IP 的证书 CN 已换成他人 | 资源确已回收（不是临时故障） |
| 被动 DNS 显示它曾承载同类业务域 | 属「未清理的引用」，有清理价值 |
| 目标是 `*.elb.amazonaws.com` | **不可被第三方认领**（见同库条目 14447：AWS ELB = Not vulnerable），禁止报「域名接管」 |
| apex 悬空 ⇒ 整域无 A | 影响 = 可用性/品牌（钓鱼域名抢注风险、用户入口失效），非机密/完整性 |

## 常见假阴性 / 误判
- **fake-ip 污染**：本机代理把 NXDOMAIN 变成 198.18.x 或直接成功 ⇒ 必须 `dig @1.1.1.1` + DoH 双证。
- **只查递归不看权威**：把负缓存 SOA 当成「域名被 registrar hold」；看 AUTHORITY 是 `elb.amazonaws.com` 还是该域自己的 NS 即可区分。
- **拿历史 IP 直连**：2022 年的 IP 现在归属别人，SNI 里是别人的证书，不代表目标域可访问。
- **把 ELB NXDOMAIN 当可接管**：ELB 命名后缀由 AWS 分配，第三方无法注册同名；类似 CloudFront `*.cloudfront.net`、Akamai `*.edgekey.net` 同样不可认领。
- 只测单一解析器就下结论：**正反两组对照**（坏目标 + 好目标）都跑一遍才算取证完整。

## 定级口径
severity low、vuln_class=logic：品牌域长期悬空、整域不可解析；无可直接利用面，按「悬空引用 / 资源已回收」如实记录，交资产报废清理。
若同类情形出现在**子域**且目标是可认领服务（S3 / Heroku / GitHub Pages / Azure Websites / Netlify 等），才升级为子域接管路线；`elb.amazonaws.com` 不在此列。