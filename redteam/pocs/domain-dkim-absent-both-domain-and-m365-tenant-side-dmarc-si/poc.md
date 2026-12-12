# M365 邮件域 DKIM 全域缺失判定：域名侧 + 租户侧双向枚举 → 判定 DMARC 是否退化为 SPF 单支柱

> 定位：本方法与 kb#1169（SPF 完全缺失 + DMARC 权威 NXDOMAIN）、kb#29415（SPF 有记录但形同虚设、不覆盖真实发信主机）互补。
> 本条覆盖第三种、也最容易被扫描器误判为"已配置"的形态——**DMARC 有策略（p=quarantine）、SPF 有记录且经多跳 include 确实覆盖 M365 出口，但 DKIM 一条都不存在**。
> 全程纯 DNS 只读：零凭据、零 HTTP、零 SMTP 发信。

## 一、前置条件

- 能出网 53/udp 的主机，装 `dig`（bind9-dnsutils / bind-utils）或 `nslookup -type=TXT`。
- 主递归器 `8.8.8.8`，复核 `1.1.1.1`。**两个独立解析器结论一致才写进报告。**
- 不需要任何账号；**不需要、也不要真的去发送伪造邮件**（本方法全部只读）。
- 预算：单域名约 15~25 次查询，串行 ≥1.2s，无写入。

## 二、判定步骤（按顺序，跳步会得出错误口径）

### 0) 起点：MX + 租户初始域（决定后面往哪查）

```bash
D=<domain>
dig +time=5 +tries=1 $D MX  @8.8.8.8
dig +time=5 +tries=1 $D TXT @1.1.1.1
```

判据：
- MX 指向 `<xxx>.mail.protection.outlook.com` ⇒ 收信在 Microsoft 365 / Exchange Online。
- TXT 里常有一条**裸的 MS 验证记录** `<TENANT>.onmicrosoft.com`（形如 `NETORGFTxxxxxxxx`）⇒ 这就是租户初始域，第 2 步拼 DKIM 名字要用。
- 拿不到就退化用 MX 目标前缀猜，并且**两套候选租户域都查**（见第 2 步），别只试一个就下结论。

### 1) 域名侧：selector 枚举（NXDOMAIN 才说明连 CNAME 都没发）

```bash
for s in selector1 selector2 default k1 google s1 s2 dkim mail; do
  echo "== $s"
  dig +time=5 +tries=1 $s._domainkey.$D TXT @8.8.8.8
done
```

判读（三者必须分清）：

| 回显 | 含义 |
|---|---|
| `status: NXDOMAIN` + AUTHORITY 是域名自身 SOA（ns03.domaincontrol.com / cloudflare 等） | **该名字任何类型都不存在，包括 CNAME**。M365 要求的 `selector1._domainkey.<domain> CNAME selector1-<domain-dashed>._domainkey.<tenant>.onmicrosoft.com` 从未发布 |
| `status: NOERROR` + `ANSWER: 0` + AUTHORITY 有 SOA | NODATA：名字存在但无该类型。若链路中有 CNAME，追到目标再查 |
| TXT 含 `v=DKIM1; k=rsa; p=` | 该 selector 真实存在。**存在 ≠ 被使用**，还要回看业务邮件是否有 `d=<domain>` 签名 |

- 别只查 `default`：M365 用 selector1/selector2；GoDaddy/Workspace 用 google；CDN/ESP 还有 cf2024-* / resend / em 等专用名。
- 域名侧全 NXDOMAIN 只是"没发布"，还不能说明密钥是否存在 —— 下一步才定性质。

### 2) 租户侧：区分"未生成"还是"未发布"（本方法的核心）

M365 把真实密钥放在租户自己的 DNS 区，名字规则：
`selector{1,2}-<domain 中的点替换成连字符>._domainkey.<tenant>.onmicrosoft.com`

```bash
T=NETORGFTxxxxxxxx          # 第 0 步从 TXT 拿到
DD=${D//./-}                # example.com -> example-com
dig +time=5 +tries=1 selector1-$DD._domainkey.$T.onmicrosoft.com TXT @8.8.8.8
dig +time=5 +tries=1 selector2-$DD._domainkey.$T.onmicrosoft.com TXT @8.8.8.8
# 租户域名可疑时，另一套候选也跑：
dig +time=5 +tries=1 selector1-$DD._domainkey.$D.onmicrosoft.com TXT @8.8.8.8
dig +time=5 +tries=1 selector2-$DD._domainkey.$D.onmicrosoft.com TXT @8.8.8.8
```

判读（**最关键的一步**）：
- 回包 AUTHORITY SECTION 为 `onmicrosoft.com. 300 IN SOA ns1-208.azure-dns.com. azuredns-hostmaster.microsoft.com.` ⇒ 查询确实打到了 Microsoft 权威区。
- 此时仍 `status: NXDOMAIN` ⇒ **M365 租户侧根本没启用/没生成 DKIM**，而不是"密钥已生成、只是域名侧忘了发 CNAME"。两者修复动作完全不同（后者只需补 CNAME），报告口径必须分开写。
- 证明"租户名没错、租户域是活的"（排除拼错的解释）：

```bash
dig +time=5 +tries=1 $T.onmicrosoft.com MX @8.8.8.8
# 期望 NOERROR + <T>.mail.protection.outlook.com
```

### 3) SPF：这一步决定 DKIM 缺失是"严重"还是"可容忍"

```bash
dig +time=5 +tries=1 $D TXT @1.1.1.1 | grep 'v=spf1'
dig +time=5 +tries=1 <include-target> TXT @8.8.8.8     # 逐跳展开
```

判据：
- 数 include 嵌套跳数（上限 10，超过即 permerror，SPF 整体失效，结论要跟着改）。
- **链尾出现 `spf.protection.outlook.com` ⇒ M365 出口已被 SPF 授权**。此时绝不能写"SPF 不覆盖 M365 / SPF 对齐失效"（本环境即有前序结论犯过此错，见第五节）。
- 结尾 `-all` = hardfail，`~all` = softfail，`?all` = neutral —— 直接决定转发场景的后果。

### 4) DMARC：看策略与对齐模式，两解析器逐字符比对

```bash
dig +time=5 +tries=1 _dmarc.$D TXT @1.1.1.1
dig +time=5 +tries=1 _dmarc.$D TXT @8.8.8.8
```

记录四件事：`p=`（none/quarantine/reject）、`adkim=` / `aspf=`（r=relaxed，s=strict）、`rua=`/`ruf=`、以及是否有 `pct=`、`sp=`。
- `p=none` ⇒ 只收报告不处置，DKIM 缺失影响较小。
- `p=quarantine`/`reject` + DKIM 全缺 ⇒ 进入第 5 步的单支柱结论。

### 5) 结论口径（按两条支柱写，不许含糊）

DMARC 只需 SPF 或 DKIM **任一通过且对齐**即放行。因此：

| 实测组合 | 正确结论 |
|---|---|
| SPF 覆盖实际出口 + DKIM 全缺 | **单支柱**：正常直发能过；转发/非预期中继必挂 |
| SPF 不覆盖实际出口 + DKIM 全缺 | 双支柱失效，任意 MTA 可冒名（口径见 kb#29415） |
| SPF 缺失 + DMARC 缺失 | 无任何约束（口径见 kb#1169） |

单支柱形态的真实影响**只能写这两条**：
- (a) 邮件无密码学完整性保护：内容与头可被中间环节篡改而不被发现，域侧无公钥可供验证任何声称来自本域的签名邮件。
- (b) 转发（forwarding）会改写源 IP 使 SPF fail，此时无 DKIM 兜底 ⇒ `p=quarantine` 会把**合法转发邮件**判入隔离区（业务可达性损失），同时失去 DKIM 对齐这条独立通道。

**不得**写"可冒充发信 ⇒ 可接管账号"；**不得**把邮件认证缺陷当作"注册/重置邮件收不到"的根因 —— 投递成败必须由收件端读数证明（见第四节）。

## 三、快速一键脚本（只读）

```bash
D=<domain>; R1=8.8.8.8; R2=1.1.1.1
q(){ dig +time=5 +tries=1 "$1" "$2" @"$3" +noall +comments +answer; sleep 1.2; }
echo "### MX";        q $D MX  $R1
echo "### TXT";       q $D TXT $R2
echo "### DMARC";     q _dmarc.$D TXT $R2
for s in selector1 selector2 default k1 google; do echo "### $s"; q $s._domainkey.$D TXT $R1; done
T=$(dig +short +time=5 +tries=1 $D TXT @$R2 | grep -oiE '[a-z0-9]+\.onmicrosoft\.com' | head -1 | cut -d. -f1)
DD=${D//./-}
for s in selector1 selector2; do echo "### tenant $s"; q $s-$DD._domainkey.$T.onmicrosoft.com TXT $R1; done
```

## 四、失败 / 误判常见原因

| 现象 | 原因 |
|---|---|
| 只查 `default._domainkey` 就写"DKIM 缺失" | M365 用 selector1/2，GoDaddy 用 google，CDN/ESP 各有专用名，覆盖面不够 |
| 两侧都 NXDOMAIN 就笼统写"DKIM 未配置" | 没区分"租户未生成"与"域侧未发布"，修复建议会写错 |
| 租户侧 NXDOMAIN 但没看 AUTHORITY | 若 AUTHORITY 不是 azure-dns，说明根本没问到 Microsoft 权威区，结论无效 |
| 一个递归器出 NXDOMAIN 就定论 | 负缓存/上游策略会污染；必须 8.8.8.8 与 1.1.1.1 一致 |
| 见到 `v=spf1` 就写"SPF 正常"或"SPF 不覆盖 M365" | 没展开 include 链；3 跳后可能就已含 `spf.protection.outlook.com` |
| include 跳数算错 | >10 跳是 permerror，会让 SPF 整体失效，结论需重写 |
| 拿 MX 存在当 DKIM 存在的证据 | MX 只说明收信路由，与签名密钥无关 |
| 把邮件认证缺陷当"注册邮件零投递"的根因 | 临时邮箱服务商多数不执行 DMARC；投递失败需收件端实测到达率才能归因 |
| 经平台 mitm 代理查 DNS | 可能拿到改写/污染答案；DNS 面一律直连 |

## 五、与前序结论冲突时的修正纪律

若历史结论称"SPF 未授权 M365 ⇒ 双支柱失效"，在拿到 include 展开证据后**必须修正**：
- 证据形态：`<D> → secureserver.net → spf-0.secureserver.net → spf.protection.outlook.com`（含 `ip4:40.92.0.0/15 ip4:40.107.0.0/16 ip4:52.100.0.0/15 ip4:52.102.0.0/16 ip4:52.103.0.0/17 ip4:104.47.0.0/17 ip6:2a01:111:f400::/48`）。
- 修正后口径：由"双支柱失效"降级为"**DKIM 单支柱缺失**"。
- 这类修正要显式写进报告，不要静默覆盖前序结论。

## 六、证伪条件（出现任一条，本条结论即不成立）

a) 任一 `selector{1,2}._domainkey.<domain>` 返回 CNAME 或 TXT；
b) `selector{1,2}-<domain-dashed>._domainkey.<tenant>.onmicrosoft.com` 在试过的租户域上解析成功；
c) SPF include 链中不含 `include:spf.protection.outlook.com`（则 SPF 确实不覆盖 M365）；
d) 取得发信方实际出口 IP 且落在 M365 授权段内 —— 这是 c 的实证版；
e) 任一外部收件箱在观察窗内收到该域经 M365 发出的邮件（说明签名/链路其实可用）。

## 七、附带线索（低置信，不得单独当 finding 报）

`_dmarc.<domain>` 的 `rua=` 可能指向与主域相似但不同的域名（差一个前缀/后缀，如 `onsecureserver.net` vs `secureserver.net`）。若该域可被第三方注册，DMARC 聚合报告将外泄给非预期实体 —— 这是邮件元数据外泄面。**必须先 WHOIS 确认归属再下结论**；预算不够就只留线索，不写 finding。