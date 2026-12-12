# 域名邮件认证策略审计：DMARC p=none / SPF ~all / 无 DKIM → From 伪造可行性判定

> 用途：只跑 DNS 就能判断「第三方能否用任意 IP 伪造 `<D>` 发信」，用于品牌滥用、OTP/重置链接钓鱼、BEC 面评估。全程只读，不接触目标业务系统。

## 0. 判据（三条同时成立才认定可伪造）

| # | 检查项 | 可伪造的取值 | 否证条件 |
|---|--------|--------------|----------|
| 1 | `_dmarc.<D>` TXT | 无记录，或 `p=none`（子域另看 `sp=` 及子域自己的 `_dmarc`） | `p=quarantine` / `p=reject` / `p=reject; sp=reject` |
| 2 | `<D>` TXT（SPF） | `~all`（softfail）、`?all`（neutral）、无 SPF、或 SPF 未覆盖真正发信源且非 `-all` | `-all` 且发信源已被覆盖 |
| 3 | `<D>` 的 DKIM 公钥 | 常见选择器全空（无泛解析） | 任一有效选择器存在且域与 From 对齐 |

DMARC 语义要点：`p=none` = 接收方只观察不处置；即使 SPF/DKIM 全部未对齐也不隔离/拒绝。`~all` = softfail，多数网关按"可疑但放行"处理。两者叠加且无 DKIM 时，`From: <D>` 可被任意 IP 使用。

## 1. 前置条件

- 能从当前网络访问公共 DNS：`1.1.1.1` / `8.8.8.8` / `https://cloudflare-dns.com/dns-query`（DoH）。
- 不需要目标侧账号、凭据、任何交互。
- **红线**：只做 DNS 查询。实际发信/建 SMTP 连接属于影响性动作，必须有明确授权，否则只报策略层结论。

## 2. 复现命令

```bash
D=<DOMAIN>

# 2.1 DMARC
dig @1.1.1.1 _dmarc.$D TXT +noall +answer
# 子域策略（若结论要覆盖子域）
dig @1.1.1.1 _dmarc.sub.$D TXT +noall +answer

# 2.2 SPF + MX + NS
dig @1.1.1.1 $D TXT  +noall +answer
dig @1.1.1.1 $D MX   +noall +answer
dig @1.1.1.1 $D NS   +noall +answer

# 2.3 交叉复验（防单解析器缓存/本地污染），两处必须逐字一致
dig @8.8.8.8 _dmarc.$D TXT +noall +answer
curl -sH 'accept: application/dns-json' \
  "https://cloudflare-dns.com/dns-query?name=_dmarc.$D&type=TXT"
curl -sH 'accept: application/dns-json' \
  "https://cloudflare-dns.com/dns-query?name=$D&type=TXT"

# 2.4 DKIM 选择器枚举 + 负对照（必须一起做）
for sel in default google selector1 selector2 s1 s2 k1 k2 mail dkim \
           amazonses ses smtp email mailer kms 20230601 20240101; do
  echo "== $sel"; dig @1.1.1.1 ${sel}._domainkey.$D TXT +short
done
echo "== NEGCTRL"; dig @1.1.1.1 $RANDOM$RANDOM$RANDOM._domainkey.$D TXT +short

# 2.5 附加面（只作补充，不改变可伪造判定）
dig @1.1.1.1 $D CAA +short
dig @1.1.1.1 $D DS  +short
dig @1.1.1.1 $D AXFR @$(dig +short NS $D | head -1)   # 预期失败即可，别指望成功
```

Python 批量版（选择器表可自行扩到 40+）：

```python
import subprocess, random, string
D = "<DOMAIN>"
sels = ["default","google","selector1","selector2","s1","s2","k1","k2",
        "mail","dkim","amazonses","ses","smtp","email","mailer","kms",
        "20230601","20240101","20250101","protonmail","zoho"]
sels.append("".join(random.choices(string.ascii_lowercase+string.digits, k=24)))  # 负对照
for s in sels:
    out = subprocess.run(["dig","@1.1.1.1",f"{s}._domainkey.{D}","TXT","+short"],
                         capture_output=True, text=True, timeout=10).stdout.strip()
    print(f"{s:32s} {'<EMPTY>' if not out else out[:120]}")
```

## 3. 判读

- DMARC 返回 `"v=DMARC1; p=none;"`（常见还有 `rua=`/`ruf=` 缺失）= 无强制处置；`p=quarantine|reject` = 该路否证。
- SPF 返回 `v=spf1 include:<云厂商> ~all` → softfail。注意 `include:` 授权的是云厂商**共享 IP 空间**（按 IP 匹配、与具体账号无关），不能据此推断"只有该云账号能发"。
- DKIM：所有常见选择器空 + 随机负对照也空 ⇒ 无可用对齐签名；若随机名也返回记录，说明存在泛解析，此条不成立（需换后缀或直接读 zone）。
- `_amazonses.<D>` 存在 SES 域验证 token 只说明该域在 SES 侧做过身份验证，**不等于配置了 DKIM 签名**，两者必须分开判断。
- CAA 空 / 无 DS 属附加信息（证书签发与 DNSSEC 面），**不能**单独作为邮件伪造证据。

## 4. 影响面（报告怎么写）

1. 该域若承载**邮箱验证码第二因子 / 找回密码链接 / 客服通知**，伪造官方发件人可显著提高 OTP 钓鱼与伪造重置链接的点击率（品牌滥用 / BEC）。
2. 验证者无需控任何基础设施：任意 VPS/云主机 + 自建 MTA 即可，`From:` 头直接写目标域。
3. 缓解建议：DMARC 升 `p=quarantine` 并最终 `p=reject`，SPF 收尾改 `-all`，配置 DKIM 并对齐，补 `rua` 监控，启用 DNSSEC + CAA。

## 5. 常见失败/误判原因

- **单解析器结论**：只看一个 resolver 可能读到缓存旧记录；关键记录必须 8.8.8.8 + DoH 双源逐字比对。
- **子域漏查**：组织域 p=reject 但子域有独立 `_dmarc`；或组织域用 `sp=none` 让子域不强制。发信域与 From 域必须逐层查。
- **泛解析**：`*._domainkey` 有通配时"每个选择器都有记录"是假象，必须随机负对照。
- **把 include 当账号白名单**：SES/SendGrid 这类 include 是共享 IP 段，第三方账号同样能命中 SPF pass。
- **把 `_amazonses` 当 DKIM**：SES 域验证 token 与 DKIM 公钥是两类记录。
- **策略层 ≠ 投递成功**：Gmail/Yahoo 等对批量发信人有额外要求与声誉模型，p=none 也可能被内容层/声誉层拦下；未经授权不要实测投递，报告里明确写"策略层判定"。[待实测] 该项需授权后补投递验证。
- **AXFR 失败不是异常**：Cloudflare 等权威默认拒绝区域传送，属正常现象，别当成发现。

## 6. 实例（脱敏保留判据值）

- `_dmarc.<D>` → `v=DMARC1; p=none;`（三源一致）
- `<D>` TXT → `v=spf1 include:<云厂商> ~all`；MX → `<云厂商> inbound-smtp`；NS → Cloudflare
- 子域 `ses.<D>` 无自身 DMARC（回落组织域 p=none），SPF 同样 `~all`
- 40+ DKIM 选择器空，随机负对照空，AXFR 被拒；CAA/DS 空
→ 结论：可伪造 `From: <D>`；仅 DNS 只读验证，未发信。

## 7. 交易所主域 + 客服子域复验（2026-11-12，finding#653）

- 时间/来源：2026-11-12T01:49–01:53Z，task#4 / finding_id=653（verdict=verified、status=confirmed）。
- `_dmarc.<D>` → `v=DMARC1; p=none;`：1.1.1.1 / 8.8.8.8 / Cloudflare DoH 三方逐字一致，无 `rua`/`ruf`，无 `quarantine`/`reject`。
- `<D>` TXT → `v=spf1 include:amazonses.com ~all`（softfail）。
- 选择器 `default` `google` `mail` `k1` `s1` `selector1` `selector2` `dkim` `smtp` `s2` → 全部 NXDOMAIN。
- `_amazonses.<D>` → 两条 SES 域身份验证 token（仅域归属，**非 DKIM 签名**）。
- 客服子域 `support.<D>`：`_dmarc.support.<D>` NXDOMAIN（回落组织域 p=none），其 SPF 亦以 `~all` 结尾。
- 本轮纯 DNS 只读，未发出任何邮件、未建 SMTP 连接 → 仅策略层结论，投递落地未验证。
