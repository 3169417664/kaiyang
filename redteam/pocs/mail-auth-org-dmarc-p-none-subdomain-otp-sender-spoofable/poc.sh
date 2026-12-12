# 发件域认证弱配置：org 域 DMARC p=none + OTP 发信子域无自有 DMARC

## 与「三缺型」通用打法的区别（先读这段）
已有通用条目 `mail-auth-missing-spf-dkim-dmarc-email-spoofing`（id 511）针对 **SPF/DKIM/DMARC 全缺** 的纯 Web 域。
本例是更隐蔽、更常见于正规站点的变体，容易被人漏判：

| 环节 | 本例表现 | 误判风险 |
|---|---|---|
| apex SPF | 无 v=spf1，只有 google-site-verification | 看到有 TXT 就以为配了 SPF |
| apex DMARC | 存在，`p=none`（只上报） | 看到 DMARC 就以为会拒收 |
| DKIM | 25+ selector 全无 | — |
| **发信子域** | 自有 SPF（include 第三方 ESP），但 `_dmarc` **NXDOMAIN → 回落 org 域 p=none** | 只查 org 域，漏掉子域；或看到子域有 SPF 就以为安全 |
| 收信 MX | 第三方企业邮（腾讯 / 阿里云邮件推送） | 误升级为「邮件接管 / OTP 截获」 |

结论分两层，必须分开写：
- **成立**：第三方可投递 From: `*@<org>` 乃至 From: `noreply@<otp子域>` 而不被策略拒收 → 高可信品牌欺骗/钓鱼。
- **不成立**：MX 在第三方 ESP，邮箱不可接管、OTP 不可截获；对站内存储型写入等链条无增量。

## 前置条件
- 任意能出 53/UDP 或 DoH 的主机，零凭据，不接触目标业务系统。
- 全程只读 DNS；**不要**做实际 SMTP 投递（未经授权）。
- 必须先知道“真正的发信子域”，来源：真实通知邮件头的 Return-Path/From、前端 chunk、后端接口回显、SPF 的 include 目标。

## 取证命令（panewslab.com 实例，换域名即可复用）
```bash
NS=hattie.ns.cloudflare.com   # 来自 dig +short NS <domain> @1.1.1.1

# 0) 权威 NS（后续一律直问，避免递归负缓存）
dig +short NS panewslab.com @1.1.1.1
#  → hattie.ns.cloudflare.com. / weston.ns.cloudflare.com.

# 1) apex SPF
dig +short TXT panewslab.com @$NS
#  → 3 x "google-site-verification=..."   （无 v=spf1 ⇒ SPF 求值 none）

# 2) apex DMARC 策略
dig +short TXT _dmarc.panewslab.com @$NS
#  → "v=DMARC1; p=none; rua=mailto:<redacted>@dmarc-reports.cloudflare.net"
#     p=none ⇒ 只上报，不隔离不拒收；无 sp= ⇒ 子域沿用该策略

# 3) 实际 OTP 发信子域（notice）单独查三件套
dig +short TXT  notice.panewslab.com @$NS
#  → "v=spf1 include:spf1.dm.aliyun.com -all"
dig +norecurse +noall +comments TXT _dmarc.notice.panewslab.com @$NS | grep status
#  → status: NXDOMAIN     （无自有 DMARC ⇒ 回落 org 域 p=none）
dig +short MX notice.panewslab.com @$NS
#  → 10 mx01.dm.aliyun.com.

# 4) DKIM 批量探 selector
for s in default google selector1 selector2 mail s1 s2 k1 dkim amazonses \
         sendgrid mailgun postmark qq exmail tencent aliyun dm alimail; do
  r=$(dig +short TXT "$s._domainkey.panewslab.com" @$NS); [ -n "$r" ] && echo "$s => $r"
done
dig +short TXT _domainkey.panewslab.com @$NS
#  → 全部无输出（未发现 DKIM）

# 5) 收信面 + 阴性对照
dig +short MX panewslab.com @$NS
#  → 5 mxbiz1.qq.com. / 10 mxbiz2.qq.com.   （腾讯企业邮 ⇒ 不可接管）
dig +short A zzq9randomnonexistent18360.panewslab.com @$NS
#  → 空（无泛解析；若非空则解析器在伪造应答，前面结论全废）

# 6) DoH 交叉（排除单一链路/截断）
curl -s "https://cloudflare-dns.com/dns-query?name=panewslab.com&type=TXT" -H 'accept: application/dns-json'
curl -s "https://dns.google/resolve?name=_dmarc.panewslab.com&type=TXT"
```

## 判据
- SPF 无 `v=spf1` ⇒ 收件方求值 `none`（注意：不是 `fail`，仍会放行）。
- DKIM 无公钥 ⇒ 无签名可验。
- DMARC 缺失 ⇒ 无策略动作；`p=none` ⇒ 有记录但动作是 none ⇒ **不拒收、不隔离**。
- 子域 `_dmarc` NXDOMAIN ⇒ 回落 org 域策略（RFC 7489 组织域回退），org 若 p=none 则子域同样可伪造。
- 三者叠加即「可伪造发件域」，定级 medium（单看是配置缺失；金融/下载分发场景可上调）。
- 反向边界：MX 指向第三方企业邮 ⇒ 不给「邮件接管」结论。

## 常见失败/误判原因
| 现象 | 原因 | 处理 |
|---|---|---|
| 全 NXDOMAIN | 打到了有负缓存的公共递归 | 直问权威 NS，加 `+norecurse` |
| 有 TXT 就判有 SPF | google/protonmail/MS 所有权验证记录 | 必须匹配 `v=spf1` 前缀 |
| 有 DMARC 就判安全 | `p=none` | 必须解析 `p=` 值 |
| 只查 org 域 | 漏掉真正发信子域 | 从邮件头/前端/接口反查发信子域 |
| 子域有 SPF 就判安全 | SPF 只约束源 IP，DMARC 才管拒收 | 子域 _dmarc 单独查 |
| 随机域名也能解析 | 泛解析黑洞 | 阴性对照必做，否则结论无效 |
| 升级成「接管邮箱/截获 OTP」 | 混淆收信托管方与发信认证 | 查 MX 归属，写明上界 |

## 报告写法
「目标域发件认证弱配置：apex 无 SPF、无 DKIM，DMARC 仅 p=none；实际验证码发信子域 <sub> 无自有 DMARC 并回落至 p=none。第三方可伪造 From: noreply@<sub> 投递而不被策略拒收，可支撑高可信品牌钓鱼。因收信 MX 托管于第三方企业邮（<esp>），本缺陷不构成邮件接管，亦无法用于截获 OTP。」