# 无 DMARC + SPF ~all（软失败）→ 品牌域 From 伪造 判定与复现

## 0. 结论形态

目标域邮件身份认证姿态为「半开」：

- apex 有且仅有一条 SPF，结尾 `~all`（softfail，不是 `-all`）；
- `_dmarc.<T>` 记录完全不存在（NXDOMAIN）；
- DKIM 选择子 `k1`、`google` 已发布公钥，但在没有 DMARC 的情况下不构成拦截条件；
- MX 指向真实邮件托管（Google Workspace），入站收信正常；
- MTA-STS / TLS-RPT / BIMI 全缺，无 DNSSEC。

⇒ 任意第三方可用 `From: *@<T>` 投递伪造邮件：收件方 SPF 结果 softfail、DMARC 无策略（不 reject 不 quarantine）、伪造方不签名也不会被 DMARC 对齐挡住。

**这是配置缺失/品牌信任面缺陷，本身不是账号接管。** 投递成功率取决于收件方对 `~all` 的处理，未实测发信时只能定性为「潜在」。

## 1. 前置条件

- 公网 DNS 解析能力即可；零凭据，不需要碰目标 HTTP 面。
- 工具：`dig`（9.x）/ `drill`；交叉验证用 DoH。
- 纪律：只做查询，**不实际发送任何邮件**。要验证投递效果只能在自建信箱做，且需另一类授权。

## 2. 采集命令（T=tactics-strategy.com，全部只读）

```bash
T=tactics-strategy.com

# 2.1 MX：确认是否有真实邮件托管（决定「伪造外发」还是「入站接管」）
dig @1.1.1.1 $T MX +noall +comments +answer
dig @8.8.8.8 $T MX +tcp +noall +comments +answer

# 2.2 apex TXT：SPF 只在这里，必须看结尾 all 机制、并确认只有一条 v=spf1
dig @1.1.1.1 $T TXT +noall +comments +answer
dig @8.8.8.8 $T TXT +tcp +noall +comments +answer
dig @9.9.9.9 $T TXT +noall +comments +answer

# 2.3 DMARC：策略只能在 _dmarc.<apex>；NXDOMAIN/0 answer 都等价于无策略
dig @1.1.1.1 _dmarc.$T TXT +noall +comments +answer
dig @8.8.8.8 _dmarc.$T TXT +tcp +noall +comments +answer
dig @carla.ns.cloudflare.com _dmarc.$T TXT +tcp +noall +comments +answer  # 权威直查，排负缓存

# 2.4 DKIM 选择子（本例 k1 / google 命中；其余常见选择子一并试）
for s in default google selector1 selector2 k1 mail s1 s2 dkim; do
  echo "== $s"; dig @1.1.1.1 $s._domainkey.$T TXT +noall +comments +answer
done

# 2.5 传输策略与品牌标识
dig @1.1.1.1 _mta-sts.$T TXT   +noall +comments +answer
dig @1.1.1.1 _smtp._tls.$T TXT +noall +comments +answer
dig @1.1.1.1 default._bimi.$T TXT +noall +comments +answer

# 2.6 DNSSEC
dig @1.1.1.1 $T DNSKEY +noall +comments +answer
dig @1.1.1.1 $T DS     +noall +comments +answer

# 2.7 DoH 交叉验证（排除递归缓存/中间件改写）
curl -s 'https://cloudflare-dns.com/dns-query?name=_dmarc.'$T'&type=TXT' -H 'accept: application/dns-json'
curl -s 'https://dns.google/resolve?name=_dmarc.'$T'&type=TXT'

# 2.8 权威 NS 清单（用于直查）
dig @1.1.1.1 $T NS +short
```

## 3. 本次实测记录（2026-11-10 15:19Z）

| 查询 | 结果 |
|---|---|
| `_dmarc.<T>` TXT | **NXDOMAIN**（记录不存在） |
| apex TXT | 仅一条 `v=spf1 include:mailgun.org ~all` |
| MX | `SMTP.GOOGLE.com`（Google Workspace 真实收信） |
| `k1._domainkey.<T>` | 已发布公钥 |
| `google._domainkey.<T>` | 已发布公钥 |
| `_mta-sts` / `_smtp._tls` / `default._bimi` | 全缺 |
| DNSSEC（DNSKEY/DS） | 未启用 |

一致性：1.1.1.1 / 8.8.8.8 / 9.9.9.9 + cloudflare-dns.com / dns.google + 权威 NS `carla.ns.cloudflare.com` 直查，UDP 与 +tcp 双通道结果一致。

## 4. 判据

| 观察 | 判定 |
|---|---|
| 单条 `v=spf1 ... ~all` | 未授权发信源 SPF=**softfail**；多数收件方只加分/标记，不据此拒收 |
| 单条 `v=spf1 ... -all` | 未授权源 SPF=fail，拒收概率高，本项大幅降级 |
| 多条 `v=spf1` | RFC 7208 permerror，实际接近 none（常见误判点，反而更强） |
| `_dmarc` NXDOMAIN 或 NOERROR/ANSWER=0 | **无 DMARC 策略**：不 reject、不 quarantine，无对齐约束 |
| `_dmarc` 有 `p=none` | 只监控不拦截，伪造仍可投递 |
| `_dmarc` 有 `p=quarantine/reject` | 伪造被拦，本项不成立 |
| `_domainkey` 有 `v=DKIM1; p=` 非空 | 该选择子有公钥；**但缺 DMARC 时不阻止未签名伪造** |
| `p=` 为空 | 密钥被吊销，等同无 |

结论口径：**「SPF 存在」≠「防伪造」**。只看到 SPF 就判安全是错的，必须同时看 `all` 机制和 `_dmarc` 策略；DKIM 已发布也不构成拦截条件。

## 5. 钓鱼链组合（与同域 Web 面拼接）

本项单独是 medium 的信任面缺陷。若同域存在可被判定的同源脚本执行面（同一项目已记载：`/img-original/{url}`、`/asset-cache/{url}` 代理原样透传上游 `Content-Type`，可让 `image/svg+xml` / `text/html` 在受信主域下执行，见 KB 634 / 992），则可组成：

1. 伪造 `From: security@<T>`（或客服/风控语气）发通知；
2. 正文链接指向 `<T>` 品牌域下的落地页（由同源脚本执行面承载），地址栏与证书都显示品牌域；
3. 落地页做凭据窃取 / 伪造登录，甚至利用同源身份发起已认证请求。

报告写法：两条 finding 分开列，链只写「可组合」，不要把未实测的发信写成已投递。

## 6. 失败与误判的常见原因

1. **查错名字**：SPF 只在 apex TXT，DMARC 只在 `_dmarc.<apex>`；查 `www.` / 业务子域会得到误导性 NODATA。
2. **只看「有 SPF」就下安全结论**：忽略 `~all` 是软失败。
3. **把 AUTHORITY 段 SOA 当记录**：不加 `+noall +answer` 会看到 SOA，误以为有解析。
4. **UDP 截断**：TXT 大时只看 TC 位，必须 `+tcp` 复验。
5. **负缓存**：递归解析器会缓存 NXDOMAIN/NODATA，换解析器或直接问权威 NS。
6. **DKIM 选择子靠猜**：常见选择子无记录只证明这些选择子没有，不能证明该域完全无 DKIM；想更全可从外发邮件头 `DKIM-Signature: s=` 反推。
7. **把入站当接管**：MX 指向 Google Workspace 等真实托管时，入站正常，不存在「拦截/接管密码重置邮件」路径，只能报外发身份伪造。
8. **把机制推断写成实测**：未发信就不能写「伪造邮件已成功投递」，只能写「配置允许伪造，投递取决于收件方策略」。

## 7. 边界与修复建议

边界（必须写进报告）：

- 入站由 Google Workspace 托管，正常收信；本项只成立外发身份伪造 / 品牌信任滥用。
- 未实际发信，投递结果属机制推断（潜在），严重度不宜超过 medium。
- 缺少 DMARC 聚合报告，也无法确认该域是否曾被冒用。

修复：

- apex 保留单条 SPF：`v=spf1 include:mailgun.org -all`（先确认所有合法发信源都在 include 内，再收紧到 `-all`）。
- 发布 `_dmarc.<T>`：`v=DMARC1; p=reject; spf=reject; adkim=s; aspf=s; rua=mailto:<聚合报告邮箱>; pct=100`，先 `p=none` 观察，再逐步收紧。
- 保持 DKIM 签名（k1/google）并在 DMARC 下启用对齐。
- 补 `_mta-sts` + `mta-sts.<T>` 策略文件、`_smtp._tls` TLS-RPT；按需 BIMI/CAA；开启 DNSSEC。
- 若存在同源脚本执行面，与本项一并修复（代理白名单 + 强制 `Content-Type`/`X-Content-Type-Options: nosniff` + `Content-Disposition: attachment`）。