# 悬空 NS 委托 → 子域接管条件：复现手册

> 适用：父区（zone apex）把某个子区委派给第三方权威（Route53 awsdns / Azure / NS1 / 自建 ns 池），而该子区的托管区已被删除，父区委托成了"指向空气的委派"（dangling / lame delegation）。
> 与 CNAME 型接管（子域指向 S3/Heroku/GitHub Pages 等被释放资源）是**两套判据**，不要混用：CNAME 型看目标 DNS 是否 NXDOMAIN；NS 委托型看**被委派的权威是否 REFUSED**。

## 0. 前置条件
- 公网 DNS 出口；无需账号、无需目标配合。
- 本机有 fake-ip 代理/企业代理时，所有 curl 加 `--noproxy '*'`，否则结论被本地 DNS 污染。
- 本机 UDP/53 被过滤时，dig 会超时而不是回 REFUSED：对父区权威改用 `+tcp`（见步骤 1），别把超时当 REFUSED。

## 1. 从父区取子区委托（关键一步）
```bash
ZONE=<zone>; SUB=<sub>

# 父区权威
dig +short NS $ZONE @1.1.1.1

# 直接问父区权威，AUTHORITY 段出现 NS 即证明委托存在（递归器问不出来）
dig +tcp +norecurse NS $SUB.$ZONE @<PARENT_NS_IP>
# 本机 UDP53 可用时也可：dig +norecurse NS $SUB.$ZONE @<PARENT_NS_IP>
```
不想自己拼就用 intodns 的 "Parent Domain NS records"（会直接列出父服务器返回的 NS 与 IP，以及是否有 glue）：
```
https://intodns.com/$SUB.$ZONE
```
> 递归解析器对这类子区只会回 SERVFAIL，**拿不到 NS**，所以必须问父区。

观察点：ADDITIONAL 段只有 OPT、没有 A 记录 = **NO GLUE**（这是 Route53 委派的常态，不影响后续判定，但说明解析器必须自己解 awsdns 的地址）。

## 2. 直连每条被委派的权威（定性核心）
```bash
for ns in <ns1> <ns2> <ns3> <ns4>; do
  echo "== $ns"
  dig +norecurse A $SUB.$ZONE @$ns +time=3 +tries=1 | grep -E 'status:|ANSWER SECTION' -A2
done
```
- 全部 `status: REFUSED`（且无 ANSWER）→ 权威上没有这个区（托管区被删）。
- 任一 `NOERROR` 且带 A/NS → 区还活着，**不是悬空委托，停止**。

## 3. 三路 DoH 交叉复核
```bash
for r in cloudflare-dns.com dns.google dns.adguard-dns.com; do
  curl -sS --noproxy '*' -H 'accept: application/dns-json' \
    "https://$r/dns-query?name=$SUB.$ZONE&type=A"; echo
done
```
成立指纹（三处一致）：
```
{"Status":2,
 "Comment":["EDE(22): No Reachable Authority at delegation <sub>.<zone>.",
            "EDE(23): Network Error <NSIP>:53 returned REFUSED for <sub>.<zone> A"]}
```
`EDE(22)` = 委派链在这里断了；`EDE(23)` = 断的原因是被委派的 NS 明确回了 REFUSED。两者同时出现才算铁证。

Google DoH（`https://dns.google/resolve?name=...&type=A`）文案不同但等价：
```
{"Status":2,"Comment":"Name servers refused query (lame delegation?) [<ip1>, <ip2>, <ip3>, <ip4>]"}
```

## 4. 同区对照（必做，防误判）
| 对照 | 期望 | 说明 |
|---|---|---|
| 名称相似但**无委托**的邻居（如 `secureid.<zone>`） | Status 3 NXDOMAIN + 父区 SOA | 证明 SERVFAIL 只出现在委托名上，不是整区坏了 |
| 一个正常在线子域（如 `www.<zone>`） | Status 0 + A | 证明解析链本身可用 |
| 父区根名 | Status 0 | 同上 |

## 5. 判定表
| 现象 | 结论 |
|---|---|
| 父区有 NS 委托 + 全部被委派 NS `REFUSED` + 对照正常 | **悬空委托成立**，子域接管条件具备 |
| NXDOMAIN | 名字不存在，不是委托，**别报接管** |
| NOERROR + 0.0.0.0 | 托管区还在（Azure 空指向这类），不是 NS 悬空 |
| 部分 NS 回 NOERROR | 区还活着 |
| 只有递归侧 SERVFAIL，没直连权威 | 未定性；必须补步骤 2。若上游屏蔽 53/UDP 造成"全 REFUSED"，改用 DoH 复核 |
| 所有子域、连父区都 SERVFAIL | 解析出口问题，先换出口 |

## 6. DNSSEC 前置（决定接管能否真正生效）
```bash
dig +short DS $SUB.$ZONE @1.1.1.1     # 必须为空
```
若父区仍挂着 DS，而新建的托管区拿不出对应 DNSKEY，解析会 bogus，**接管无效**。先查再谈接管。

## 7. Route53 NS 集复用型接管（控制权路径，条件描述）
前提：父区委托里的 NS 全部形如 `ns-xxxx.awsdns-YY.{com|net|org|co.uk}`（Route53）。

- AWS 允许对**任意域名**创建 hosted zone，不校验父区授权。
- 每个 zone 的 NS 集从 Route53 有限池里随机分配。
- 因此第三方可反复创建/删除同名托管区，直到分配到的 NS 集与父区委托记录完全一致（**命中任一 TLD 的 NS 名即可**，不必四条全中）→ 立即成为该子区的权威服务器。
- 拿到权威后可下发：`A`（钓鱼/勒索页）、`CNAME`（劫持认证跳转）、`MX`（伪造该子域邮件）、`TXT`（完成 DV 证书域名验证，绕过分域所有权校验）。
- 影响放大点：`secure*` 这类命名（securedev/secureprod/securetst）通常是安全/认证环境，且父区级 Cookie（Domain=.<zone>）会被浏览器发到这些子域 → 一旦流量被引过去可截获会话。
- 前置：第 6 节 DS 必须为空；否则接管无效。
- 可执行脚本见 kb 713（probe / claim / verify 三段），需攻击者自有 AWS 账号（目标自己的 AWS 凭据通常无 route53 权限）。
- 其他 provider 的同类形态（Azure TrafficManager/Websites 的 NS 委派、NS1、自建 ns 池）判据完全一致；只需换掉第 7 节的 NS 集复用可行性论证。

## 8. 实测样本（只读取证）

### 8.1 2026-11-09 task#8 / finding#460：`www2.<zone>`
父区 `supervielle.com.ar`（Route53 托管，vanity NS ns3/ns4/ns5.supervielle.com.ar）。
父区权威 54.152.166.70（TCP 53；本机 UDP53 被过滤）`dig +tcp +norecurse NS www2.<zone>` → `status: NOERROR`，AUTHORITY 4 条：

| 子区 | 父区委托 NS（NO GLUE） | 被委派权威回显 |
|---|---|---|
| www2 | ns-67.awsdns-08.com / ns-1181.awsdns-19.org / ns-2038.awsdns-62.co.uk / ns-835.awsdns-40.net | 四台逐一直查 `A www2.<zone>` 均 `status: REFUSED`（无 ANSWER） |

- ns4 190.210.54.226 / ns5 200.80.204.226 返回同一 NS 集（排除单台父区权威异常）。
- Cloudflare DoH：`Status 2` + `EDE(22): No Reachable Authority at delegation www2.<zone>.` + `EDE(23): Network Error 205.251.195.67:53 returned REFUSED`。
- Google DoH：`Status 2` + `Name servers refused query (lame delegation?) [205.251.196.157, 205.251.195.67, 205.251.199.246, 205.251.192.67]`。
- AdGuard DoH：`Status 2`。
- DNSSEC：`dig +short DS www2.<zone> @1.1.1.1` → 空 → 无 DNSSEC 阻断，接管路径不被 bogus 卡住。
- 对照：`secureid.<zone>` NXDOMAIN、apex NOERROR、`www.<zone>` 正常 A → 排除整区解析故障。

### 8.2 2026-11-09 task#3 / finding#376：`securedev` / `secureprod` / `securetst`
父区同为 `supervielle.com.ar`：

| 子区 | 父区委托 NS（NO GLUE） | 被委派权威回显 |
|---|---|---|
| securedev | ns-1842.awsdns-38.co.uk 205.251.199.50 / ns-929.awsdns-52.net 205.251.195.161 | `205.251.195.161:53 returned REFUSED` |
| secureprod | ns-368.awsdns-46.com / ns-994.awsdns-60.net / ns-1520.awsdns-62.org / ns-1821.awsdns-35.co.uk | `205.251.193.112:53 returned REFUSED` |
| securetst | ns-1065.awsdns-05.org / ns-907.awsdns-49.net / ns-374.awsdns-46.com / ns-1793.awsdns-32.co.uk | `205.251.195.139:53 returned REFUSED` |

对照：同区 `secureid`（无委托）回 NXDOMAIN(SOA ns3)，`supervielle.com.ar` 根名回 Status 0 + A；三路 DoH 一致。

> 两次取证均遵守只读约束，**未创建/认领任何 Route53 托管区**，所以"已接管"未验证；已验证的是"父区委托存在 + 被委派权威全部拒绝服务 + 无 DS 阻断"这一确定性事实（即接管前置条件成立）。