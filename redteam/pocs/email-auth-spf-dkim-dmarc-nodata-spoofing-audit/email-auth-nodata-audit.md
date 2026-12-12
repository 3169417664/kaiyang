# 域名邮件身份认证缺失（SPF / DKIM / DMARC 全 NODATA）判定与复现

## 0. 结论形态

全部邮件认证记录 NODATA ⇒ 收件方对 `From: *@<TARGET>` 无法做任何身份校验：
SPF 结果 `none`、DMARC 无 `p=` 策略（不 reject / 不 quarantine）、DKIM 无公钥可验。
任何第三方都能假冒该域发信（含"密码重置 / 账号安全"类通知）。

**这是一项配置缺失（security-misconfiguration），本身不是接管。**
能否升格为可利用链条，取决于 §4 的三个附加条件。

## 1. 前置条件

- 只要公网 DNS 解析能力，不需要任何凭据，不需要碰目标 HTTP 面。
- 工具：`dig`（9.x）或 `drill`；交叉验证可用 DoH（curl）。
- 纪律：只做查询，**不实际发送任何邮件**（发信验证属另一类授权范围）。

## 2. 采集命令（T=目标域，全部只读）

```bash
T=target.example

# 2.1 MX：有无显式邮件托管
dig @1.1.1.1 $T MX +noall +comments +answer
dig @8.8.8.8 $T MX +tcp +noall +comments +answer

# 2.2 apex TXT：SPF 必须在这里（v=spf1 开头），注意可能有多条 TXT
dig @8.8.8.8 $T TXT +tcp +noall +comments +answer

# 2.3 DMARC：策略只能在 _dmarc.<apex>
dig @8.8.8.8 _dmarc.$T TXT +tcp +noall +comments +answer

# 2.4 DKIM：常见选择子（不是全集，见 §5 误判）
for s in default google selector1 selector2 mail s1 s2 k1 dkim; do
  echo "== $s"; dig @1.1.1.1 $s._domainkey.$T TXT +noall +comments +answer
done

# 2.5 传输策略与品牌标识
dig @1.1.1.1 _mta-sts.$T TXT +noall +comments +answer
dig @1.1.1.1 _smtp._tls.$T TXT +noall +comments +answer
dig @1.1.1.1 default._bimi.$T TXT +noall +comments +answer
dig @1.1.1.1 _submission._tcp.$T SRV +noall +comments +answer
dig @1.1.1.1 _imaps._tcp.$T SRV +noall +comments +answer
dig @1.1.1.1 _autodiscover._tcp.$T SRV +noall +comments +answer

# 2.6 SaaS 域名验证残留（旧持有人留下的可认领记录）/ 通配测试
for n in mailchimp sendgrid mailgun postmark amazonses ses zendesk _spf spf; do
  echo "== $n"; dig @1.1.1.1 $n.$T A TXT +noall +comments +answer
done
dig @1.1.1.1 zzq7x9rand.$T TXT MX +noall +comments +answer   # 随机标签：判通配

# 2.7 DoH 交叉验证（排除递归缓存/中间件改写）
curl -s 'https://cloudflare-dns.com/dns-query?name=_dmarc.'$T'&type=TXT' \
     -H 'accept: application/dns-json'

# 2.8 注册与 DNSSEC（判断是否新注册/是否可被第三方影响）
curl -s "https://rdap.publicinterestregistry.org/rdap/domain/$T" | head -c 2000

# 2.9 隐式 MX 回落目标是否真的能收信（决定"伪造外发"还是"入站接管"）
curl -s "https://internetdb.shodan.io/$(dig +short @1.1.1.1 $T A | head -1)"
```

## 3. 判据

| 观察 | 判定 |
|---|---|
| `status: NOERROR` 且 `ANSWER: 0`，AUTHORITY 段有 SOA | **NODATA**：名字存在、该 RRtype 不存在 ⇒ 该策略缺失 |
| `status: NXDOMAIN` | 名字不存在。apex TXT 出现要先排查域是否有效；`_dmarc.`/`_domainkey.` 前缀出现等价于无策略 |
| apex TXT 有 `v=spf1` | SPF 存在，看 `all` 机制：`-all` 严格、`~all` 软失败、`?all` 等同无 |
| **多条** `v=spf1` TXT | RFC 7208 permerror，实际效果接近 none（常见误判点） |
| `_dmarc` 有 `p=none` | 只监控不拦截，伪造邮件仍可投递（只多一条聚合报告） |
| `_dmarc` 有 `p=quarantine/reject` | 伪造被拦，本项不成立 |
| `_domainkey` 有 `v=DKIM1; p=` | 该选择子存在且 `p=` 非空 |
| `p=`（空值） | 密钥被吊销，等同无 |

**必须双解析器 + UDP/TCP 一致**再下结论（UDP 512B 截断只看 TC 位会误判；单一解析器的负缓存可能给你过期答案）。
组合判定：只有 `SPF 无 + DMARC 无` 才构成"任意主机可声称是该域发信源"；
若 DMARC 存在 `p=reject/quarantine`，即便 SPF 缺失也拦得住（DMARC 需要 SPF 或 DKIM 对齐才有通过路径，二者皆缺 ⇒ 必然 fail）。

## 4. 何时算可利用（升级/降级边界）

成立为 medium 级"邮件伪造面"需同时满足：
1. 目标有对外品牌与真实用户（存在被冒充的信任价值）；
2. 有账号体系，且存在可无认证枚举注册邮箱的 oracle（响应文案差异 / 时序差 / 409 vs 200）；
3. 攻击者能把"已确认存在的邮箱 + 伪造的 @域 发件人"组合成定向钓鱼（如伪造密码重置通知）。

**证伪/降级边界（必须写进报告）**：
- 无 MX 且隐式回落 A 地址的 25/tcp 无监听 ⇒ 发往 `@域` 的邮件投递不到，**不存在"拦截/接管管理员重置邮件"的接管路径**，只能伪造外发身份；不要按"邮件基础设施接管"上报。
- 无 DKIM 记录同时说明该域没有正规外发签名链路，进一步支持"该域当前不靠邮件做关键业务"的解读，严重度不宜拔高。
- 大量 SaaS 验证 TXT/CNAME 残留才会引入"第三方认领/子域接管"面；本条普查为全 NODATA，该面不成立。

## 5. 失败与误判的常见原因

1. **查错名字**：SPF 只在 apex TXT；DMARC 只在 `_dmarc.<apex>`；对 `www.` / `api.` 查会得到误导性的 NODATA。
2. **把 AUTHORITY 段的 SOA 当成记录**：不加 `+noall +answer` 就会看到 SOA 行，误以为"有解析"。
3. **UDP 截断**：TXT 集合大时只看到 `flags: tc`；必须 `+tcp` 复验。
4. **负缓存**：递归解析器会缓存 NODATA（按 SOA minimum），换解析器或直接 `@ns1.<ns-domain>` 问权威。
5. **DKIM 选择子是猜测**：常见 9 个全 NODATA 只证明"这些选择子无公钥"，不能证明"该域完全没有 DKIM"。结论表述要收窄；想更全可从外发邮件头 `DKIM-Signature: s=` 反推选择子。
6. **通配符**：不测随机标签就断言"某前缀不存在"不可靠。
7. **SPF 多条**：看到有一条 `v=spf1` 就判"有 SPF"是错的，多记录=permerror。
8. 目标走 CNAME 到托管 DNS（Cloudflare 等）时，`dig +trace` 会看到中间层，判据仍以最终权威 answer 为准。

## 6. 复现链（仅授权范围内，不实际发信）

1. 按 §2 拿到 NODATA 全表，按 §3 定性。
2. 用已有的邮箱存在性 oracle 枚举平台注册用户邮箱（如 `/api/verification?email=` 文案差异、`/api/reset_password` 时序差、注册接口 409 vs 200）。
3. 用任意可控 SMTP 中继以 `MAIL FROM:<任意>`、`From: security@<T>`、`Return-Path`/`Reply-To` 同样伪造，验证收件方（自建信箱）落点：在原始头里应看到 `Authentication-Results: ... spf=none; dkim=none; dmarc=none`。
4. 报告只描述能力与前提，**不投递到真实第三方信箱**。

## 7. 修复建议

- apex 单条 SPF：`v=spf1 include:<idp> -all`（只保留一条）。
- `_dmarc.<T>`：`v=DMARC1; p=reject; spf=reject; adkim=s; aspf=s; rua=mailto:...; pct=100`，先 `p=none` 观察再收紧。
- 启用 DKIM 签名并在 DNS 发布公钥（选择子随签名头 `s=`）。
- `_mta-sts.<T>` TXT + `mta-sts.<T>` 策略文件、`_smtp._tls` TLS-RPT；按需 BIMI/CAA；开启 DNSSEC。
- 若该域确实不发信，用 `v=spf1 -all` + `p=reject` 显式宣告"此域不发信"，比留空更能抵御伪造。
