# 域名邮件认证面体检：SPF / DMARC / DKIM / MX / DNSSEC 一轮判定

> 用途：给任意主站域名做「能否被任意第三方 MTA 冒名发信」的 10 分钟判定。
> 零凭据、零 HTTP、零 SMTP —— 全部是 DNS TXT/DS/MX 只读查询，可安全对任何目标执行。
> 结论只落在「邮件信誉 / 社工风险」，**不要**写进资金下发或获卡链路。

## 一、前置条件

- 一台能跑 `dig`（或 `host`/`nslookup`）的主机；`pip install pyspf` 可选。
- 无需任何凭据，无需与目标 HTTP 面交互。
- 铁律：**先定权威 NS，再问权威**；公共解析器只作交叉验证（排除缓存/污染）。
- 若目标走平台 mitm 代理导致 DNS/HTTP 异常，一律 `--noproxy '*'` 直连。

## 二、判定步骤

### 0) 权威边界（必做第一步）

```bash
dig +short NS <domain> @1.1.1.1
dig +trace TXT _dmarc.<domain>        # 末跳应由权威 NS 亲答 SOA
# 记录：SOA <domain>. <ttl> IN SOA <ns1> <hostmaster> ...
```

判据：末跳 ANSWER 来自权威 NS、带 `aa` 位 ⇒ 后续所有结论可信；否则先解决 DNS 路径。

### 1) 根域 SPF

```bash
dig +time=6 +tries=2 TXT <domain> @<ns1> +noall +comments +answer
# 判据：status NOERROR + ANSWER:0（只有 AUTHORITY/SOA）⇒ 无任何 TXT ⇒ SPF 不存在
```

再用 pyspf 求值确认（`none` ≠ `~all`，也 ≠ 被拒绝）：

```bash
python3 - <<'PY'
import spf
for ip in ('203.0.113.7','45.33.32.156','172.67.158.200'):
    print(ip, spf.query(i=ip, s='admin@<domain>', h='mail.attacker.example',
                        receiver='mx.victim.example', timeout=10).check())
PY
# 期望：('none', 250, '') × N
```

注意：查到 TXT 不等于有 SPF，可能是 `google-site-verification=`；必须 `grep -c 'v=spf1'` 或 pyspf 求值。

### 2) DMARC（最关键）

```bash
for r in <ns1> <ns2> 1.1.1.1 8.8.8.8 208.67.222.222 84.200.69.80 77.88.8.8 156.154.70.1 64.6.64.6; do
  printf '%-18s ' "$r"; dig +time=6 +tries=2 TXT _dmarc.<domain> @$r +noall +comments | head -1
done
```

判据：
- 全 `status: NXDOMAIN` 且 `flags: qr aa rd`（权威应答）⇒ **DMARC 完全缺失**（比 `p=none` 更弱，连报告都没有）。
- 有记录但 `p=none` ⇒ 有监控无处置，仍可伪造（弱于 quarantine/reject）。
- 变体也要查：`_DMARC`（大写）、`_dmarc.www`、`_dmarc.mail`。
- 双复核：`host -t TXT _dmarc.<domain> 1.1.1.1`、`nslookup -type=TXT _dmarc.<domain> 8.8.8.8`、DoH `https://cloudflare-dns.com/dns-query?name=_dmarc.<domain>&type=TXT`（`"Status":3` = NXDOMAIN）。

### 3) DKIM selector 枚举

```bash
for s in default google selector1 selector2 s1 s2 k1 k2 mail dkim email \
         cloudflare-1 em resend sendgrid mailchimp amazonses postmark sparkpost \
         mandrill brevo mailjet 20220101 20230101 20240101 20250101 20260101; do
  printf '%-12s ' "$s"; dig +short TXT $s._domainkey.<domain> @<ns1>
done
# 另查：_domainkey.<domain>、dkim.<domain>、mail._domainkey.<domain>
```

判据：全部无输出（NXDOMAIN）且 HIT 0 ⇒ 无任何 DKIM 公钥，收件端无法验签，伪造者连私钥都不用碰。
坑：单条 `dig` 偶发 IPv6 超时会被脚本误记为 HIT —— 必须单独复测该 selector（@权威 + @1.1.1.1 + DoH 三路）。

### 4) wildcard 阴性对照（排除「泛解析伪造 NXDOMAIN」）

```bash
dig +time=4 +tries=1 TXT zz9rand-a1.<domain> @<ns1> +noall +comments   # 期望 NXDOMAIN
dig +time=4 +tries=1 A   zz9rand-b2.<domain> @<ns1> +noall +comments   # 期望 NXDOMAIN
```

若随机名反而有答案 ⇒ 该区有 wildcard，前面所有 NXDOMAIN 结论作废，需改判。

### 5) MX / Null-MX（收信面）

```bash
dig +time=6 +tries=2 MX <domain> @<ns1> +noall +comments +answer
```

判据：
- `ANSWER:0` 且无 `0 .` ⇒ 无 MX 且非 RFC7505 Null MX；按 RFC5321 §5.1 隐式回落 apex A —— 那些 A 通常是 CDN anycast，**不是 MTA**，即该域本身不具备收信能力。
- `0 .` ⇒ Null MX，显式宣告不收信（另一种形态，语义不同）。
- 再枚举 `mail/send/email/notify/smtp/mx/mx1/mx2/pop/imap/webmail` 的 A 与 MX 作旁证（全 NXDOMAIN 更硬）。
- 25/587 端口探测若全超时，先测 gmail-smtp-in.l.google.com:25 作对照；本机出站被封时**不能**用该结果判目标。

### 6) DNSSEC

```bash
dig +time=5 +tries=1 DS <domain> @a.gtld-servers.net +noall +comments +authority
# 判据：ANSWER:0 且 AUTHORITY 含 NSEC3 + RRSIG（覆盖证明「无 DS」）
dig DNSKEY <domain> @<ns1> +noall +comments +answer
dig +dnssec A <domain> @1.1.1.1 +noall +comments   # 无 ad 位
curl -s "https://rdap.verisign.com/com/v1/domain/<domain>" | grep -o '"delegationSigned":[a-z]*'
# 正对照：dig +dnssec DS cloudflare.com @1.1.1.1 → flags 含 ad
```

判据：无 DS / 无 DNSKEY / 无 ad 位 / `delegationSigned:false` ⇒ 无 DNSSEC，应答本身无完整性保护，可被投毒或伪造。

### 7) 纵深缺失

```bash
dig +short CAA <domain> @<ns1>                 # 空 = 任意 CA 可签发（钓鱼 HTTPS）
dig +short TXT _mta-sts.<domain>               # 空 = 不能强制收信 TLS
dig +short TXT _smtp._tls.<domain>             # 空 = 收信降级无告警
dig +short TXT default._bimi.<domain>          # 空 = 无品牌标识校验
dig +time=10 +tries=1 AXFR <domain> @<ns1>     # "; Transfer failed." = 正常，记录集即全部
```

## 三、结论口径（必须严格）

成立 ⇒ 任意第三方 MTA 可直接以 `*@<domain>` 伪造发件人投递，构成**品牌钓鱼**与对本站客服/买家的**社工风险**。

**不得升级为**：
- 获卡/上分/资金链路（邮件面与业务面无因果关系）；
- 「可注册他人账号」或「可接管会话」（无实证的连带推断）。

若同站泄露了管理员邮箱（如 Apache 错误页 `ServerAdmin` / `data-cfemail` 首字节 XOR 还原），可将其作为「被冒用身份具体是谁」的佐证，但仍只落邮件信誉面。

定级建议：**medium**（品牌信誉面）。

## 四、证伪条件

1. `_dmarc.<domain>` 返回 `v=DMARC1; p=quarantine|reject` 且 `sp` 覆盖子域；
2. 根域或发信子域存在 `-all`（hardfail）的 SPF 且接收方执行；
3. 实测同域伪造信在主流接收方被判 quarantine/reject；
4. 该区存在 wildcard（随机名有答案），需重做全部 NXDOMAIN 判定。

## 五、失败常见原因

| 现象 | 原因 |
|---|---|
| 各解析器结果不一致 | 单解析器缓存/污染；必须同时查权威 NS |
| 查到 TXT 就以为有 SPF | 可能是 `google-site-verification` / `v=DKIM1` 等无关 TXT |
| `~all` 当成已防护 | softfail 在无 DMARC 时不产生处置 |
| `p=none` 当成已防护 | 只收集报告，不阻止投递 |
| 单条 dig 无输出被记为 HIT | IPv6 超时假象；必须三路复测该 selector |
| 无 MX 就判「无收信」 | 需区分 NODATA 与 RFC7505 Null MX（`0 .`） |
| 25/587 全超时当阴性证据 | 先跑 gmail-smtp-in 对照判断本机出站策略 |

## 六、已验证实例（可直接对照参数）

### bitxex.cloud（task#23 / finding_id=197，2026-11-18T12:08Z，dig 9.20.24）

```bash
# 权威边界：Cloudflare 托管
dig +short NS bitxex.cloud @1.1.1.1
#   cortney.ns.cloudflare.com.
#   jack.ns.cloudflare.com.

# ① SPF：无
dig +time=6 +tries=2 bitxex.cloud TXT @1.1.1.1 +noall +comments +answer
#   status: NOERROR, flags: qr rd ra, ANSWER: 0
#   AUTHORITY: bitxex.cloud. 1800 IN SOA cortney.ns.cloudflare.com. ...
#   （无任何 v=spf1；@8.8.8.8 同形）

# ② DMARC：连 p=none 都没有
dig +time=6 +tries=2 _dmarc.bitxex.cloud TXT @1.1.1.1 +noall +comments
#   status: NXDOMAIN, flags: qr rd ra
#   DoH: https://cloudflare-dns.com/dns-query?name=_dmarc.bitxex.cloud&type=TXT → {"Status":3}

# ③ DKIM：15 个 selector 全空（直连权威 +norecurse，flags: qr aa）
for s in default selector1 selector2 google k1 k2 mail dkim s1 s2 smtp protonmail cm mandrill smtpapi; do
  printf '%-12s ' "$s"; dig +time=4 +tries=1 +short TXT $s._domainkey.bitxex.cloud @cortney.ns.cloudflare.com
done
#   全部 [空]；阴性对照 _dmarc.zz9rand-q.bitxex.cloud → flags: qr aa + NXDOMAIN（无泛解析）

# ④ 纵深与收信面
dig +short MX  bitxex.cloud @1.1.1.1   # 空（NODATA，仅 SOA）
dig +short CAA bitxex.cloud @1.1.1.1   # 空 ⇒ 任意 CA 可签发
dig +short DS  bitxex.cloud @1.1.1.1   # 父区 cloud 亦 NODATA，无 DNSKEY
dig +time=10 +tries=1 AXFR bitxex.cloud @cortney.ns.cloudflare.com   # "; Transfer failed."
```

判定：SPF 缺失 + DMARC NXDOMAIN + DKIM 全空三条判据齐备 ⇒ 任意第三方 MTA 可把
`From:` 伪造成 `*@bitxex.cloud`（如「客服」「提币成功」「重置密码」通知），收件方网关
没有任何 SPF/DKIM/DMARC 依据拦下。无 MX 只说明该域不收信，**不影响** From 伪造。
按 RoE 未做任何实际 SMTP 投递。

### 历史实例

| 目标 | 任务/发现 | 关键证据 |
|---|---|---|
| joo-casino-joo.com | task#268 / finding_id=4175 | 63 selector 全空、7 解析器 + 2 DoH 一致、RDAP delegationSigned:false |
| cryptogiftscard.com | task#178 / finding_id=1247 | SPF/DMARC/DKIM 全缺 |
| winners.club 等 5 域 | task#614 | apex TXT 仅 protonmail-verification，MX 全 NODATA |
| aeget.com | — | DMARC `p=none`、SPF `~all`（有记录但不处置） |

## 七、取证纪律

- 只读 DNS，**不实际发信**（发信是对外副作用，超 RoE）。
- 不把客户/无关资产名写进结论；一域名一条结论，勿跨品牌串联。
- 每条关键判定至少「权威 NS + 两个公共解析器 + 一家 DoH」四路一致，再下结论。