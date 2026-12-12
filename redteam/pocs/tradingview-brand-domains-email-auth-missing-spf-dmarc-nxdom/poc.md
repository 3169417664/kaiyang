# TradingView 品牌域邮件发件人认证缺失（SPF / DMARC / DKIM 全无）判定与复现

## 0. 结论

TradingView 名下三个品牌根域：

- `tradingview-widget.com`
- `tradingview-gateway.com`
- `xstaging-widget.tv`

权威区内**没有任何发件人认证材料**：

| 检查项 | 结果 | 含义 |
|---|---|---|
| apex `TXT` | `status=NOERROR, ANSWER: 0`（NODATA） | 无 `v=spf1` ⇒ 收件方 SPF 求值 `none`（不是 fail） |
| `_dmarc.<D>` `TXT` | `status=NXDOMAIN` | 完全没有 DMARC 记录，无 `p=` 策略，不 reject / 不 quarantine |
| `*._domainkey.<D>` `TXT` | 40+ 常见 selector 全无记录 | 无可验 DKIM 公钥 |
| apex `MX` | `status=NOERROR, ANSWER: 0` | 三域本身不收信 |
| apex `CNAME` | 无 | 不是指向别处托管区的别名 |
| apex `A` | `18.160.46.x` / `13.249.30.x` | TradingView 自有 CloudFront 段（说明域归其所有，不是停放域） |

⇒ 任意第三方都能以 `From: *@tradingview-widget.com`（及另两域）投递，收件方网关没有任何策略依据拒收。
属**邮件身份认证配置缺失（email-spoofing 面）**，本身不是接管。

## 1. 正对照（关键，别省）

同品牌的主域是强配置，反证检测方法没问题、问题只在这三域：

```bash
dig TXT _dmarc.tradingview.com @8.8.8.8
#  → v=DMARC1; p=reject; rua=mailto:dmarc@tradingview.com

dig TXT tradingview.com @8.8.8.8
#  → v=spf1 +a +mx include:_spf.google.com include:amazonses.com ... -all
```

注意区分：强配置的是 `tradingview.com` / `xstaging.tv`；缺配的是 `xstaging-widget.tv`（多了 `-widget` 后缀），不是同一个域。

## 2. 前置条件

- 只要公网 DNS（53/UDP，必要时 +tcp），零凭据。
- 本机若有 HTTP 代理/TUN，dig 需 `--noproxy`/直连，避免中间件改写。
- 纪律：**只读查询，不发任何 SMTP、不做投递验证**（投递属另一授权范围）。

## 3. 采集命令（D = 目标域，逐个换着跑）

```bash
D=tradingview-widget.com

# 3.1 先定权威 NS，后面一律直问权威，绕开递归负缓存
NS=$(dig +short NS $D @1.1.1.1 | head -1)     # 例：ns-1258.awsdns-29.org.

# 3.2 SPF（只在 apex TXT）
dig +norecurse +noall +comments +answer @$NS TXT $D
dig +tcp +noall +comments +answer @$NS TXT $D

# 3.3 DMARC（只在 _dmarc.<apex>）
dig +time=6 +tries=2 +comments @$NS TXT _dmarc.$D

# 3.4 MX（判断该域是否收信）
dig +norecurse +noall +comments +answer @$NS MX $D

# 3.5 DKIM selector 普查（不是全集，结论表述要收窄）
for s in default google selector1 selector2 mail s1 s2 k1 k2 dkim dkim1 dkim2 \
         smtp mx amazonses sendgrid mailgun postmark; do
  printf '== %s ' "$s"; dig +short @$NS TXT $s._domainkey.$D
done

# 3.6 多解析器交叉验证（排除单一解析器负缓存）
dig +short TXT _dmarc.$D @1.1.1.1
dig +short TXT _dmarc.$D @8.8.8.8
curl -s "https://cloudflare-dns.com/dns-query?name=_dmarc.$D&type=TXT" \
     -H 'accept: application/dns-json'
```

三域都跑一遍；本目标三域结果完全一致（apex TXT/MX NODATA、`_dmarc` NXDOMAIN、selector 全空、无 apex CNAME）。

## 4. 判据表

| 观察 | 判定 |
|---|---|
| `status: NOERROR` 且 `ANSWER: 0`（AUTHORITY 段有 SOA） | 该 RRtype 不存在 = **NODATA**，策略缺失 |
| `status: NXDOMAIN` | 名字不存在；出现在 `_dmarc.` / `_domainkey.` 前缀上等价于**完全没有策略** |
| apex TXT 出现 `v=spf1` | SPF 存在，看结尾：`-all` 严格 / `~all` softfail（仍可伪造）/ `?all` 等同无 |
| 出现**两条**及以上 `v=spf1` | RFC 7208 permerror，实际效果接近 `none` |
| `_dmarc` 有 `p=none` | 只监控不拦截，伪造仍可投递 |
| `_dmarc` 有 `p=quarantine/reject` | 本条不成立（即便是 SPF 缺失也拦得住） |
| `p=`（空值） | 密钥吊销，等同无 |

组合判据：**SPF 无 + DMARC 无** 同时成立 ⇒ 任意主机可自称该域发信源。
每条至少两个解析器 + UDP/TCP 一致再下结论（TXT 集合大时会截断，只看 `tc` 位会误判）。

## 5. 影响边界（写报告必须带上）

- 三域**无 MX**、隐式 MX 回落 A 的地址不提供 25 端口 ⇒ 不存在"拦截/接管入站重置邮件"的路径，只能**伪造外发身份**（品牌 / 显示名钓鱼）。
- 无 DKIM 记录同时说明该域没有正规外发签名链路，进一步说明它不靠邮件做关键业务，严重度按 low~medium 报，不要拔高。
- 该面与「域名/子域接管」是两件事：本条只覆盖 DNS 邮件认证面，不构成目标域接管。

## 6. 常见失败/误判原因

1. 查错名字：SPF 只在 apex TXT，DMARC 只在 `_dmarc.<apex>`；对 `www.` / `api.` 查会得到误导性 NODATA。
2. 把 AUTHORITY 段的 SOA 当成记录（不加 `+noall +answer` 就会看到）。
3. 只问本地递归：NODATA 会按 SOA minimum 负缓存，必须换解析器或直问权威 NS。
4. 未做正对照：没有同品牌强配置域做对照，就无法排除"本机 DNS 环境异常"。
5. 把 selector 普查当成"完全没有 DKIM"：只能说"这些 selector 无公钥"，更全的做法是从真实外发邮件头 `DKIM-Signature: s=` 反推。
6. 没有测通配随机标签就断言某前缀不存在。
7. 走本机 HTTP 代理/TUN 时未 `--noproxy`，可能拿到被改写的应答。

## 7. 修复建议

- apex 发布单条 `v=spf1 ... -all`（该域不发信就直接 `v=spf1 -all`）。
- 发布 `_dmarc.<D>`：`v=DMARC1; p=reject; spf=reject; adkim=s; aspf=s; rua=mailto:...; pct=100`（先 `p=none` 观察）。
- 如需发信则启用 DKIM 并在 DNS 发布公钥（selector 与签名头 `s=` 对应）。
- 可选：`_mta-sts` / `_smtp._tls` / BIMI / CAA / DNSSEC。