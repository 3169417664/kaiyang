# 品牌域邮件发件人认证缺失 → 可伪造官方 From 发信（交易所主品牌 + 白标品牌双域）

> 适用：白标/多品牌交易所、SaaS 站群做品牌滥用评估。
> 只读 DNS，零凭据、零 SMTP 投递。结论只落「邮件信誉 / 社工（钓鱼）风险」，**不得**升级成资金链路或账号接管。

## 一、前置条件

- 一台能出网 53/udp 的主机 + `dig`（bind9-dnsutils / bind-utils）；`curl` 用于 RDAP。
- 系统代理环境一律 `--noproxy '*'`，否则解析/RDAP 可能被中间层改写造成假阴性。
- 铁律：**先取权威 NS，再问权威**；公共解析器（8.8.8.8 / 1.1.1.1）只做交叉验证，排除缓存与负缓存假象。
- 品牌域清单要先枚举全：主品牌域、白标品牌域、`mgbx.io` 一类近似/旧域、发信子域（otp./mail.），以及 `_dmarc.<子域>` 兜底。

## 二、判定步骤与命令（D 换成目标域）

```bash
D=mgbx.com
NS=$(dig +short NS $D | head -1)          # 例：daisy.ns.cloudflare.com.

# ① DMARC（最关键，判"有没有处置策略"）
dig +time=6 +tries=2 @$NS _dmarc.$D TXT +noall +comments +answer
dig +time=6 +tries=2 @8.8.8.8 _dmarc.$D TXT +noall +comments
# 子域兜底
for s in mail account support www; do dig +time=5 +tries=1 +short @8.8.8.8 TXT _dmarc.$s.$D; done

# ② SPF（判终结修饰符，不是"有没有 TXT"）
dig +time=6 +tries=2 @8.8.8.8 $D TXT +noall +comments +answer | grep 'v=spf1'

# ③ DKIM selector 枚举（同时看有没有对齐的发信源）
for s in google default mail email s1 s2 k1 k2 selector1 selector2 lark larksuite feishu \
         amazonses sendgrid mailchimp resend postmark; do
  printf '%-12s ' "$s"; dig +time=4 +tries=1 +short @8.8.8.8 TXT $s._domainkey.$D
done

# ④ 收信面 + 纵深
dig +short @8.8.8.8 MX $D
dig +short @8.8.8.8 CAA $D
dig +short @8.8.8.8 TXT _mta-sts.$D
curl --noproxy '*' -s "https://rdap.verisign.com/com/v1/domain/$D" | grep -o '"delegationSigned":[a-z]*'
```

## 三、判据（四条同时成立才判"可伪造"）

| # | 检查 | 成立（可伪造） | 判否 |
|---|---|---|---|
| 1 | `_dmarc.<D>` TXT | `NXDOMAIN`（连 p=none 都没有）或 `p=none` | `p=quarantine` / `p=reject`（且 `sp` 覆盖子域） |
| 2 | 根域 SPF 终结符 | `~all`（softfail，不产生处置） | `-all`（hardfail） |
| 3 | DKIM | 全无，或只有非对齐的第三方 selector（如仅 `google._domainkey`）且无 DMARC 强制 | 有与 From 域对齐的 selector + DMARC enforce |
| 4 | 子域/白标域 | `_dmarc.<sub>` NXDOMAIN，白标域 SPF/DMARC/MX 三无 | 兜底 `sp=reject` 或子域各发 reject |

补充口径：
- `SPF 有多条 v=spf1` → permerror，等价于无有效 SPF（比 ~all 更弱）。
- 无 MX **不影响** 伪造 From：伪造发件不需要目标域具备收信能力；MX 指向第三方 SaaS（如 Lark 飞书）只说明收信托管，与冒名发信无关。
- 查到 TXT 不等于有 SPF：必须 `grep 'v=spf1'`，`google-site-verification=` / `apple-domain-verification=` / `verification-code-site-App_lark` 都是无关 TXT。
- 无 CAA + `delegationSigned:false` 只作为「基础设施卫生面」补强（任意 CA 可签发钓鱼证书），不单独定级。

## 四、本目标实测回显（2026-11-18 UTC，dig 9.20.24，全程只读）

```
# ① mgbx.com 没有任何 DMARC（权威 NS 亲答）
dig @daisy.ns.cloudflare.com _dmarc.mgbx.com TXT
  -> status: NXDOMAIN, flags: qr aa rd;  ANSWER: 0

# ② SPF：仅授权 Lark/Google，终结符 ~all
dig @8.8.8.8 TXT mgbx.com
  -> "v=spf1 +include:spf.onlarksuite.com include:_spf.google.com ~all"
  -> 以及 3×google-site-verification / apple-domain-verification / verification-code-site-App_lark

# ③ DKIM：只有 Google 一个 selector
dig @8.8.8.8 TXT google._domainkey.mgbx.com
  -> "v=DKIM1;k=rsa;p=MIIBIjANBgkqhkiG9w0BAQEFAAOCAQ8A…"（2048 位）
default/mail/s1/s2/k1/k2/k3/selector1/selector2/lark/larksuite/feishu 等 15 个 -> NXDOMAIN，且无 CNAME

# ④ 收信托管在第三方 Lark SaaS
dig @8.8.8.8 MX mgbx.com
  -> 5 mx1.larksuite.com. / 10 mx2.larksuite.com.（A 18.139.153.173）

# ⑤ 白标品牌域 mg250.net：SPF / DMARC / MX 三条全无
dig @ns-681.awsdns-21.net mg250.net TXT        -> ANSWER: 0
dig @ns-681.awsdns-21.net mg250.net MX         -> ANSWER: 0
dig @ns-681.awsdns-21.net _dmarc.mg250.net TXT -> status: NXDOMAIN, flags: qr aa rd

# ⑥ 近似域 mgbx.io 只到监控级别
dig @8.8.8.8 TXT _dmarc.mgbx.io                -> "v=DMARC1; p=none;"

# ⑦ 域控/纵深（补强，不定级）
curl --noproxy '*' https://rdap.verisign.com/com/v1/domain/mgbx.com
  -> status: ["client transfer prohibited"]; secureDNS.delegationSigned = false; CAA NOERROR/NODATA
```

判定：①+②+③ 三条齐备，白标域 ⑤ 更弱（三无）⇒ 收件方网关没有 SPF/DKIM/DMARC 依据拒收冒名邮件，
可把 `From:` / 显示名伪造成 `support@mgbx.com`、`noreply@mg250.net` 等官方身份，对交易用户实施
假充值/提现到账通知、假客户端更新（APK 下载）、伪密码重置与 KYC 补录诱导。**仅 DNS 取证，未投递任何邮件。**

## 五、失败 / 误判的常见原因

| 现象 | 原因与处理 |
|---|---|
| 公共解析器 NXDOMAIN，权威 NS 有记录 | 负缓存/中间层改写；以权威 NS `+norecurse` 亲答为准 |
| 查到 TXT 就以为有 SPF | 多为 `google-site-verification` / `v=DKIM1`；必须 `grep 'v=spf1'` |
| `~all` 当成已防护 | softfail 在无 DMARC 时不产生任何处置 |
| `p=none` 当成已防护 | 只收报告，不隔离不拒收 |
| 只有 `google._domainkey` 就认为有 DKIM 保护 | 无 DMARC 对齐强制 + 私钥不在攻击者手上也可冒用「他人」身份，DKIM 不能阻止第三方从自己 MTA 直发（From 与 d= 不对齐时收件方只能靠 DMARC 判） |
| 无 MX 就判「无邮件风险」 | 伪造 From 不需要目标域收信；MX 指向第三方 SaaS 不改变结论 |
| 单条 dig 空结果记为 HIT 或 MISS | IPv6 超时假象；该 selector 用权威 NS + 1.1.1.1 至少两路复测 |
| 25/587 全超时当作阴性证据 | 先测 `gmail-smtp-in.l.google.com:25` 判断本机出站策略，别用它判目标 |
| 区里有泛解析 | 随机名 `zz9rand.<D>` 有答案 ⇒ 之前所有 NXDOMAIN 结论作废，重做 |

## 六、影响边界（写报告必须严格）

- 成立范围：**品牌滥用 / 钓鱼 / 社工面**。
- 不成立：不能因此得到目标主机接口、命令执行、文件读写、凭据、内网可达点；不构成可直接 `register_session` 或 `tunnel_deploy` 的成果。
- 危害实现依赖「从自有 MTA 向真实用户投递」，属对外副作用；未获明确授权时**只出 DNS 证据，不投递**。

## 七、修复建议

1. `mgbx.com`：发 `v=DMARC1; p=reject; rua=mailto:...; ruf=mailto:...; adkim=s; aspf=s`；SPF 末位改 `-all`。
2. `mgbx.io`：由 `p=none` 提升到 `p=reject`。
3. `mg250.net` 等无收/发信需求的品牌域：发 `v=spf1 -all` + `v=DMARC1; p=reject; sp=reject`。
4. 为实际发信源（Lark/Google/自建 MTA）配置与 From 域对齐的 DKIM 并定期轮换；高价值域同时上 DNSSEC、MTA-STS、TLS-RPT。
5. 所有子域用 `sp=reject` 兜底，避免 `_dmarc.mail/account/support` 全部 NXDOMAIN。