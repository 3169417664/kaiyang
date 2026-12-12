# bitbaby.com 邮件发件人认证缺失取证（From 域可被任意第三方 MTA 伪造）

## 结论

| 项 | 实测结果 | 含义 |
|---|---|---|
| 权威 NS | `vip7.alidns.com.` / `vip8.alidns.com.`（SOA=vip7.alidns.com. hostmaster.hichina.com.） | 判定一律以权威亲答为准 |
| SPF | `"v=spf1 +include:spf.onlarksuite.com -all"`（唯一一条） | `-all` 只约束 **MAIL FROM/Return-Path（信封）**，不约束 `From:` 头 |
| DMARC | `_dmarc.bitbaby.com` → **NXDOMAIN**（flags: qr aa rd, ANSWER:0） | 收件方**没有任何 From 域策略**可以依据拒收 |
| DKIM | 47 个常见 selector 全部 NXDOMAIN（HITS=0） | 根域无签名公钥，收件方无签名可验 |
| 泛解析 | 随机标签 TXT/A 均 NXDOMAIN | 上述 NXDOMAIN 判定真实有效 |
| CAA / DS / DNSKEY / MTA-STS / TLS-RPT / BIMI | 均 NODATA 或空 | 纵深防护也缺 |
| MX | 1 mx1 / 5 mx2 / 10 mx3.larksuite.com | 根域可正常收信 ⇒ 冒名 `support@bitbaby.com` 可信度高 |
| 子域反差 | `service02.bitbaby.com`：SPF `-all` + `_dmarc ... p=reject; rua=...` + `mail._domainkey` k=rsa 已发布 | 真实发件子域已加固，**根域漏配** |

⇒ 外部验证者可用自有信封域（SPF 自洽通过）配 `From: noreply@bitbaby.com` 投递，收件方无 DMARC 策略可拒，构成官方域品牌钓鱼与社会工程前提。

## 能力边界（必读）
本机出站 25/587 全部超时（`mx1.larksuite.com:25` 6.04s、`mx.smtp.is:25` 6.02s、`gmail-smtp-in.l.google.com:25` 12.03s TimeoutError，无 SMTP banner，443 refused/timeout），**未做实际投递验证**。
结论口径是「可伪造前提成立」，不是「已成功投递进收件箱」。写报告时不要越界表述。

## 前置
1. 任意 DNS 客户端（dig / nslookup / dnspython），能直连公网 53 或走 DoH。
2. 零凭据、零账号，全程只读 DNS。
3. 不要用本地递归解析器的结果做单点结论：负缓存会把「本次没查到」放大成假阴性。

## 复现步骤

```bash
D=bitbaby.com
# 1) 确定权威 NS，后续结论以权威亲答为准
dig +short NS $D @1.1.1.1
#   -> vip7.alidns.com. / vip8.alidns.com.
NS=vip7.alidns.com

# 2) SPF：存在，但只作用于信封发件人
dig -4 +time=6 @$NS TXT $D +noall +answer
#   -> "$D. IN TXT \"v=spf1 +include:spf.onlarksuite.com -all\""（另含 yandex/google 站点验证 TXT）

# 3) DMARC：完全缺失（核心判据）
dig -4 +time=6 @$NS TXT _dmarc.$D +comments
#   -> status: NXDOMAIN, flags: qr aa rd; ANSWER: 0; AUTHORITY: 1 ($D. SOA vip7.alidns.com.)

# 4) 多解析器 + DoH 交叉印证（排除单点缓存）
dig -4 +time=6 _dmarc.$D TXT @1.1.1.1
dig -4 +time=6 _dmarc.$D TXT @8.8.8.8
dig -4 +time=6 _dmarc.$D TXT @208.67.222.222
curl -s 'https://cloudflare-dns.com/dns-query?name=_dmarc.'$D'&type=TXT' -H 'accept: application/dns-json'
#   -> {"Status":3}  （3 = NXDOMAIN）
curl -s 'https://dns.google/resolve?name=_dmarc.'$D'&type=TXT'
#   -> {"Status":3}

# 5) DKIM：常见 selector 全枚举（根域无公钥）
for s in default google selector1 selector2 selector3 selector4 s1 s2 s3 k1 k2 k3 \
         mail mail1 mail2 dkim dkim1 email lark larksuite feishu engagelab smtp smtpapi \
         amazonses sendgrid mandrill mailchimp; do
  r=$(dig -4 +time=4 +short TXT $s._domainkey.$D @$NS)
  [ -n "$r" ] && echo "HIT $s -> $r"
done
#   -> 全部无输出（TOTAL_HITS=0）

# 6) 阴性对照：无泛解析，前述 NXDOMAIN 判定真实有效
dig -4 +time=4 TXT zz9rand-a1q.$D @$NS    # -> NXDOMAIN, flags: qr aa rd
dig -4 +time=4 A   zz9rand-b2q.$D @$NS    # -> NXDOMAIN, flags: qr aa rd

# 7) include 链展开，确认 SPF 本身不是 permerror（不是靠它挡住的）
dig -4 +short TXT spf.onlarksuite.com @1.1.1.1    # -> "v=spf1 include:spf1.onlarksuite.com ~all"
dig -4 +short TXT spf1.onlarksuite.com @1.1.1.1   # -> 8×ip4:... + ~all  （总 DNS 查询数=3 < 10）

# 8) 收信面（说明冒名可信度）
dig +short MX $D @1.1.1.1   # -> 1 mx1 / 5 mx2 / 10 mx3 .larksuite.com

# 9) 反差取证（强烈建议）：真实发件子域已加固
dig +short TXT service02.$D @$NS
dig +short TXT _dmarc.service02.$D @$NS
dig +short TXT mail._domainkey.service02.$D @$NS
#   -> SPF "v=spf1 include:spf.email.engagelab.com -all"
#      DMARC "v=DMARC1;p=reject;rua=..."
#      mail._domainkey "v=DKIM1; k=rsa; p=..."（已发布）

# 10) 纵深缺失（可选，凑完整画像）
dig +short CAA $D @$NS            # NODATA
dig +short DS $D @a.gtld-servers.net   # NODATA
dig +short DNSKEY $D @$NS         # NODATA
dig +short TXT _mta-sts.$D @$NS   # 空
dig +short TXT _smtp._tls.$D @$NS # 空
dig +short TXT default._bimi.$D @$NS  # 空
dig AXFR $D @vip7.alidns.com      # "; Transfer failed."（不可区传送）
```

子域 `www` / `m` / `api` / `mail` / `web-api` / `file` 的 `_dmarc` 同样全部 NXDOMAIN。

## 判据
- `_dmarc.<域>` = NXDOMAIN 或 NOERROR/ANSWER=0 ⇒ **完全没有 DMARC**，From 域可伪造（最强）。
- `p=none` 且无 `sp=` ⇒ 策略只监控，仍可投递（次强）。
- `p=quarantine` / `p=reject` ⇒ 收件方会隔离/拒收，**此路不通**（除非找到 `sp=` 未覆盖的子域做 From）。
- SPF 为单条记录且 `-all`：只说明信封域硬失败，**不能**推出 From 不可伪造。
- SPF 多于一条 `v=spf1` ⇒ permerror，比 `~all` 更松。
- 任一 selector 返回带 `p=` 的有效 DKIM 公钥 ⇒ 该域可签名，需另找未签名的 From 域/子域。

## 常见失败原因 / 假阴性来源
- 只查本地递归解析器：会读到负缓存里的旧 NXDOMAIN，或反过来被运营商 DNS 改写。必须直连权威 NS 复核。
- 域有泛解析：任何随机标签都返回记录，此时 NXDOMAIN 型判据全部失效，必须先做随机标签阴性对照。
- 看到 SPF `-all` 就下「不可伪造」结论：混淆了信封发件人（MAIL FROM）与显示发件人（From:）。
- DKIM 只试 `default`：selector 是自定义的，务必枚举一批常见值（含云厂商默认值）。
- 用 DoH 时被本机代理/中间层改写：命令行 curl 加 `--noproxy '*'`，或直连 53。
- 把「根域缺 DMARC」当高危：若目标根域无 MX、也不用于发信，则是配置类低危；本目标有 MX（larksuite）且实际用于事务邮件与客服，才升到 medium。

## 修复建议
根域补 `v=DMARC1; p=reject; rua=mailto:dmarc@<域>; sp=reject; adkim=s; aspf=s; pct=100`（先 p=none 观察两周再收紧），并按发信通道发布对应 selector 的 DKIM 公钥；同时给所有会发信的子域补 DMARC。

## 来源
task#22 / finding_id=271（finding_checks.verdict=verified，findings.status=confirmed）。2026-11-18T14:23–14:24Z，执行机 Linux shell（dig 9.20.24），全部只读 DNS，未向任何地址发信；原始日志 evidence_dns.log（149 行）。