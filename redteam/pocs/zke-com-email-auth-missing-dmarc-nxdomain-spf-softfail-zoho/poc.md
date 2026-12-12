# zke.com 官方域邮件发件人认证缺失 → 可伪造 *@zke.com 发信

> 适用：交易所/金融站点的品牌域邮件信誉面评估。
> 只读 DNS，零凭据、零 SMTP 投递。结论只落「邮件信誉 / 社工（钓鱼）风险」，**不得**升级成资金链路或账号接管。

## 一、前置条件

- 一台能出网 53/udp 的主机 + `dig`（bind9-dnsutils / bind-utils）。
- 系统代理环境一律 `--noproxy '*'`（curl 侧）；dig 直连解析器即可，但要**同时**问权威 NS 与至少两个公共解析器。
- 铁律：**先取权威 NS，再问权威**；公共解析器（1.1.1.1 / 8.8.8.8 / 9.9.9.9）只做交叉验证，排除递归缓存与负缓存假象。
- 域清单：主品牌域、发信子域（otp./mail./noreply.）、`_dmarc.<子域>` 兜底，一并查。
- 本目标不需要凭据、不需要访问 HTTP 面、不需要 BP/资产。

## 二、判定步骤与命令（D 换成目标域）

```bash
D=zke.com
NS=$(dig +short NS $D | head -1)      # 本目标：serena.ns.cloudflare.com.

# ① DMARC —— 最关键，判「有没有处置策略」
dig +time=6 +tries=2 +norecurse +comments @$NS TXT _dmarc.$D
dig +time=6 +tries=2 +short @1.1.1.1 TXT _dmarc.$D
dig +time=6 +tries=2 +short @8.8.8.8 TXT _dmarc.$D
dig +time=6 +tries=2 +short @9.9.9.9 TXT _dmarc.$D
# 子域兜底
for s in mail otp support account www; do
  printf '%-8s ' "$s"; dig +time=5 +tries=1 +short @8.8.8.8 TXT _dmarc.$s.$D
done

# ② SPF —— 判终结修饰符，不是「有没有 TXT」
dig +time=6 +tries=2 +short @8.8.8.8 TXT $D | grep 'v=spf1'

# ③ DKIM selector 枚举（TXT 与 CNAME 都要查）
for s in zoho zmail mail default email smtp k1 s1 k2 s2 selector1 selector2 \
         zohomail 20230601 20240101 zkesign zkes; do
  printf '%-12s TXT=' "$s"; dig +time=4 +tries=1 +short @8.8.8.8 TXT $s._domainkey.$D | tr '\n' ' '
  printf ' CNAME='; dig +time=4 +tries=1 +short @8.8.8.8 CNAME $s._domainkey.$D
  echo
done

# ④ 收信面与纵深
dig +short @8.8.8.8 MX $D
dig +short @8.8.8.8 TXT _mta-sts.$D
dig +short @8.8.8.8 TXT _smtp._tls.$D

# ⑤ 负对照：排除区泛解析
dig +short @8.8.8.8 A zz9rand.$D
```

## 三、判据（四条同时成立才判「可伪造」）

| # | 检查 | 成立（可伪造） | 判否 |
|---|---|---|---|
| 1 | `_dmarc.<D>` TXT（权威 NS 亲答） | `NXDOMAIN`（连 p=none 都没有）或 `NOERROR/ANSWER=0`；或 `p=none` | `p=quarantine` / `p=reject`（且 `sp=` 覆盖子域） |
| 2 | 根域 SPF 终结符 | `~all`（softfail，不产生处置） | `-all`（hardfail） |
| 3 | DKIM | 全无，或只有非对齐的第三方 selector 且无 DMARC 强制 | 有与 From 域对齐的 selector + DMARC enforce |
| 4 | 纵深 | 无 MTA-STS / TLS-RPT（不阻止冒名，只说明卫生面薄弱） | 有 `_mta-sts` 策略且 `enforce`（仍不阻止伪造，只防降级） |

补充口径：
- `SPF 有多条 v=spf1` → permerror，等价于无有效 SPF（比 ~all 更弱）。
- 无 MX **不影响** 伪造 From：伪造发件不需要目标域具备收信能力；MX 指向 Zoho 只说明收信托管，反证该域确有真实邮件业务（受害者面更真实）。
- 查到 TXT 不等于有 SPF：必须 `grep 'v=spf1'`；`google-site-verification=` / `apple-domain-verification=` / `zoho-verification=` 都是无关 TXT。
- SPF softfail 在**没有 DMARC** 时，收件方一般只加分/标记，仍会投递 —— 这是本条的危害落点。

## 四、本目标实测回显（2026-11-18 13:25–13:37 UTC，dig 9，全程只读，未投递邮件）

```
# ① DMARC 在权威 NS 上就不存在（不是缓存问题）
dig +norecurse +comments TXT _dmarc.zke.com @serena.ns.cloudflare.com
  -> ;; ->>HEADER<<- opcode: QUERY, status: NXDOMAIN ...
     flags: qr aa; QUERY: 1, ANSWER: 0, AUTHORITY: 1
dig +short TXT _dmarc.zke.com @8.8.8.8 / @1.1.1.1 / @9.9.9.9
  -> （三者均为空）

# ② SPF：仅授权 Zoho 发信，终结符 ~all
dig +short TXT zke.com @8.8.8.8
  -> "v=spf1 include:zoho.com ~all"

# ③ DKIM：15 个常见 selector 的 TXT/CNAME 全空
zoho/zmail/mail/default/selector1/selector2/k1/s1/smtp/zohomail
/20230601/20240101/zkesign/zkes  -> （全部无记录）

# ④ 收信托管在 Zoho Mail —— 该域确有真实业务邮件
dig +short MX zke.com @8.8.8.8
  -> 10 mx.zoho.com. / 20 mx2.zoho.com. / 50 mx3.zoho.com.

# ⑤ 纵深
TXT _mta-sts.zke.com   -> 空
TXT _smtp._tls.zke.com -> 空
```

判定：①+②+③ 三条齐备 ⇒ 收件方网关没有任何 SPF/DKIM/DMARC 依据拒收冒名邮件。
可把 `From:` / 显示名伪造成 `support@zke.com`、`noreply@zke.com`、`security@zke.com`，
对交易用户实施假充值/提现到账通知、假客户端更新（APK 下载）、伪密码重置与 KYC 补录诱导。
**本条仅为 DNS 取证，未发送任何邮件。** 严重度按纯配置缺失定为 low（无直接服务器侧影响）。

## 五、失败 / 误判的常见原因

| 现象 | 原因与处理 |
|---|---|
| 公共解析器 NXDOMAIN，权威 NS 有记录 | 负缓存/中间层改写；以权威 NS `+norecurse` 亲答为准 |
| 查到 TXT 就以为有 SPF | 多为 `*-verification`；必须 `grep 'v=spf1'` |
| `~all` 当成已防护 | softfail 在无 DMARC 时不产生任何处置 |
| `p=none` 当成已防护 | 只收报告，不隔离不拒收 |
| 只有 `zoho._domainkey` 之类单 selector 就认为有 DKIM 保护 | DKIM 只证明「某 selector 私钥持有方」可签名；第三方从自有 MTA 直发时 From 与 d= 不对齐，只有 DMARC 能拦 |
| 无 MX 就判「无邮件风险」 | 伪造 From 不需要目标域收信；MX 指向 Zoho 不改变结论 |
| 单条 dig 空结果记为 HIT 或 MISS | UDP 丢包假象；该 selector 用权威 NS + 1.1.1.1 至少两路复测，必要时 `+tcp` |
| 25/587 全超时当作阴性证据 | 先测 `gmail-smtp-in.l.google.com:25` 判断本机出站策略 |
| 区里有泛解析 | 随机名 `zz9rand.<D>` 有答案 ⇒ 之前所有 NXDOMAIN 结论作废，重做 |

## 六、影响边界（写报告必须严格）

- 成立范围：**品牌滥用 / 钓鱼 / 商务邮件欺诈（BEC）/ 社工面**。
- 不成立：不能由此得到目标主机接口、命令执行、文件读写、凭据、内网可达点；不构成可直接 `register_session` 或 `tunnel_deploy` 的成果。
- 危害实现依赖「从自有 MTA 向真实用户投递」，属对外副作用；未获明确授权时**只出 DNS 证据，不投递**。

## 七、修复建议

1. 立即发布 `_dmarc.zke.com TXT "v=DMARC1; p=quarantine; rua=mailto:dmarc@zke.com; adkim=s; aspf=s"`，观察 2–4 周后提升到 `p=reject`，并用 `sp=reject` 兜底所有子域。
2. 根域 SPF 末位由 `~all` 改为 `-all`；若 Zoho 三 MX 之外还有自建发信源（营销/通知），先并入 SPF 再收紧。
3. 为 Zoho 域启用并发布 DKIM（zoho selector，2048 位），保证与 From 域对齐。
4. 上线 MTA-STS（`_mta-sts` TXT + `https://mta-sts.zke.com/.well-known/mta-sts.txt`，mode: enforce）与 TLS-RPT（`_smtp._tls`）。
5. 建议同时上 DNSSEC 与 CAA（限制可签发证书的 CA），降低钓鱼证书配套风险。