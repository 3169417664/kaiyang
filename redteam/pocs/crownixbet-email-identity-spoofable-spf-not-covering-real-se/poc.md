# 域名邮件身份可伪造判定：SPF 存在但不覆盖真实发信主机 + DMARC 完全缺失 + 业务邮件实际由免费 Gmail 发出

> 与通用模板 kb#1169（`domain-email-auth-posture-spf-dmarc-missing-spoofable`）的关系：
> 那条针对「SPF 完全缺失，v=spf1 计数 = 0」；本条补的是更常见也更容易被扫描器漏判的形态 ——
> **SPF 有记录但形同虚设**，并把「真实发信身份」从收到的邮件原文里取出来做对照。
> 零凭据、零 HTTP、零 SMTP 发信；纯 DNS 只读 + 本地 .eml 只读解析。

## 一、前置条件

- 一台能出网做 DNS 的主机（dig / host / nslookup / DoH 均可）。
- 一批目标的真实业务邮件原文（`.eml`）：最省事是自建 MX sink（25/tcp 可入站）在注册、找回密码、OTP 流程里收信；也可用手里已有的邮件。
- 不需要任何账号；**不需要、也不要真的去发送伪造邮件**（本方法全部为只读判定）。

## 二、判定步骤（按顺序，缺一步结论就可能跑偏）

### 1) 先取权威 NS，并确认"记录集是完整的"

```bash
D=<domain>
dig +short NS $D
NS=$(dig +short NS $D | head -1)
# 顺手排除"还有没被发现的邮件身份记录"：区传送（一般会被拒，被拒是好消息 = 前面枚举的就是全部）
dig +time=6 +tries=1 AXFR $D @$NS      # 期望 "; Transfer failed."
```

### 2) DMARC：必须看 flags，不能只看 NXDOMAIN

```bash
dig +noall +comments +answer TXT _dmarc.$D @$NS
```

判据（关键）：
- `status: NXDOMAIN` **且** `flags: qr aa` ⇒ 权威 NS 明确应答该记录不存在 —— 不是缓存造成的 NXDOMAIN，也**不是 `p=none`**。
- 再在 `@1.1.1.1` / `@8.8.8.8` / `@1.0.0.1` 各复现一次，并测 `_dmarc.www.$D`、大写 `_DMARC.$D` 变体。
- 如果有 `v=DMARC1; p=none`，不能写"缺失"（那是有策略但不处置），要如实标注 `p=none`。

实测回显：
```
;; ->>HEADER<<- opcode: QUERY, status: NXDOMAIN, id: 28176
;; flags: qr aa rd; QUERY: 1, ANSWER: 0, AUTHORITY: 1, ADDITIONAL: 1
;; AUTHORITY SECTION:
crownixbet.com. 1800 IN SOA lennon.ns.cloudflare.com. dns.cloudflare.com. ...
```
⇒ 无 DMARC 策略、无对齐要求、无 rua/ruf 报告。

### 3) 根域 SPF：先把冒充者剔掉

```bash
dig +short TXT $D @1.1.1.1
```

只认以 `v=spf1` 开头的那条；`google-site-verification=` / `v=DKIM1` 之类都不是 SPF。

实测：
```
"google-site-verification=J_tda-14oV7UzOut6RcJiEYTB1R2IBZT47PcvzL_-q8"
"v=spf1 include:_spf.mx.cloudflare.net ~all"
```
记下两个关键点：**全库只有 1 条 spf1、只有 1 个 include**（所以不存在多 SPF permerror 的替代解释）；结尾是 **`~all`（softfail）**。

### 4) SPF 展开 + 逐 IP 成员判定（本条的核心判据）

```bash
dig +noall +answer _spf.mx.cloudflare.net TXT @1.1.1.1
# -> "v=spf1 ip4:104.30.0.0/19 ip6:2405:8100:c000::/38 ~all"

python3 - <<'PY'
import ipaddress
nets = [ipaddress.ip_network('104.30.0.0/19'),
        ipaddress.ip_network('2405:8100:c000::/38')]
for ip in ['20.230.184.103',                     # 真实发信/出网主机（由邮件头 Received-from 得到）
           '74.125.227.136', '209.85.216.65',    # Gmail 中继（sink 实收）
           '162.159.205.11']:                    # 目标自身 MX
    a = ipaddress.ip_address(ip)
    print(ip, any(a in n for n in nets))
PY
```

判据：**只要真实发信 IP ∉ SPF 授权网段，SPF 对这套真实邮件就毫无约束力**；`~all` 只是 softfail，多数 MTA 不做拒收/隔离。
不要因为 `dig TXT $D` 里看到 `v=spf1` 就下"SPF 已配置、不可伪造"的结论 —— 这是本条最容易漏判的点。

### 5) DKIM selector 枚举（必须包括 CDN / ESP 专用 selector）

```bash
for s in default google selector1 selector2 s1 s2 k1 mail dkim \
         20230601 20250101 cf2024-1 cf2024-2 cf2024-3 cloudflare-1 cf2023-1 em resend; do
  printf '%-14s ' $s; dig +short $s._domainkey.$D TXT @$NS | head -c 60; echo
done
```

实测：17 个里**唯一存在** `cf2024-1._domainkey`：
```
"v=DKIM1; h=sha256; k=rsa; p=MIIBIjANBgkqhkiG9w0BAQEFAAOCAQ8AMIIBCgKCAQEAiweykoi+o48IOGuP7GR3X0MOExCUDY/BCRHoWBnh3rChl7WhdyCxW3jgq1daEjPPqoi7sJvdg5hEQVsgVRQP4DcnQDVjGMbASQtrY4WmB1VebF+RPJB2ECPsEDTpeiI5ZyUAwJaVX7r6bznU67g7LvFq35yIo4sdlmtZGV+i0H4cpYH9+3JJ78k..."
```
其余 16 个 selector 全 NXDOMAIN。`cf2024-*` 是 Cloudflare Email Routing 专用 selector。

**关键补充：存在的 key ≠ 被使用**。要回到第 6 步核对真实邮件是否带 `d=$D` 的 DKIM 签名；本案例 21/21 封都是 `d=gmail.com`，说明本域 DKIM 从未参与业务流 ⇒ 伪造者连 RSA 私钥都不用碰。

### 6) 从真实邮件原文里取"真实发信身份"（把理论风险坐实）

```bash
# 逐封统计唯一值，不要只看一封
for f in *.eml; do
  tr -d '\r' < "$f" | grep -aE '^(Received: from \[|Return-Path:|From:|DKIM-Signature:|Subject:)'
done | sort | uniq -c | sort -rn
```

判据组合：
- `Return-Path` / `From` 是**免费邮箱**（如 `xxx@gmail.com`），而显示名是目标品牌 ⇒ 品牌只存在于显示名与正文文案里，**不是发信域**；
- `DKIM-Signature: ... d=gmail.com`（以及 `X-Google-DKIM-Signature: ... d=1e100.net`）⇒ 本域侧不存在任何对齐基线；
- `Received: from [127.0.0.1] ([<真实源站 IP>]) by smtp.gmail.com with ESMTPSA` ⇒ 应用在源站上登录第三方邮箱账号代发。

统计口径：**N 封全部一致**才能写"全部 / 21 of 21"，一封不算。

### 7) 放大器（写报告时一并给，不单独定级）

```bash
dig +short gmail.com TXT @1.1.1.1 | grep -i spf        # 真实发信域自身的 SPF
dig +short _dmarc.gmail.com TXT @1.1.1.1               # 实测 p=none ⇒ 伪造该地址多数接收端也不拒收
dig +short CAA $D @1.1.1.1                             # 空 = 任意 CA 可签发
dig +dnssec +noall +answer +comments $D DS @1.1.1.1    # ANSWER 0 且无 ad 位 = 无 DNSSEC，DNS 层亦无完整性兜底
dig +short TXT _mta-sts.$D @1.1.1.1                    # 空 = 无 MTA-STS 强制 TLS
dig +short TXT _smtp._tls.$D @1.1.1.1                  # 空 = 无 TLS-RPT 失败告警
dig +short TXT default._bimi.$D @1.1.1.1               # 空 = 无 BIMI
```

实测：`gmail.com` 的 DMARC 为 `v=DMARC1; p=none; sp=quarantine; rua=mailto:mailauth-reports@google.com`；本域 CAA 空、DS `ANSWER: 0` 且无 `ad` 位、`_mta-sts` / `_smtp._tls` / `default._bimi` 全 NXDOMAIN；两个权威 NS AXFR 均 `; Transfer failed.`。

## 三、结论口径（必须严格）

成立 ⇒ `From: <品牌名> <任意@$D>` 可零成本构造，且不受本域 SPF / DKIM / DMARC / DNSSEC 任何一道约束，构成对管理员/用户的高可信社工与设备审批钓鱼面。定级 **medium**。

**已验证 / 未验证 必须分开写**：
- 已验证：DMARC 权威 NXDOMAIN、SPF 不覆盖真实发信 IP、唯一 DKIM key 未被业务邮件使用、真实业务邮件（OTP + 重置）全部由免费 Gmail 身份发出。
- 未验证：接收端实际是否照收、受害者是否会点击/提交口令 —— 除非真的发了信并拿到端到端读数，否则一律写"未验证"。
- **不得**升级为"可接管账号 / 可重置他人密码"：邮件身份伪造是社工前置面，不是认证绕过。
- 若目标自有域存在可枚举/可抢注的官方 Gmail 身份，可作为放大器单独描述（本案例中该 Gmail 地址已被实测为平台真实注册账号）。

## 四、失败 / 误判常见原因

| 现象 | 原因 |
|---|---|
| 只看 `dig +short TXT` 第一条就下结论 | TXT 里混着 google-site-verification，SPF 可能在第二行 |
| 有 `v=spf1` 就判"已防护" | 没做 include 展开与逐 IP 成员判定；本条的核心就在这一步 |
| 把 `~all` 当成 hardfail | softfail 在无 DMARC 时不产生处置 |
| 见到 `status: NXDOMAIN` 就认定缺失，但没看 `qr aa` | 递归缓存 / 上游劫持也会给 NXDOMAIN；必须是权威应答 |
| 只查 `default._domainkey` | CDN/ESP 专用 selector（cf2024-1 / resend / em 等）会漏 |
| 找到 DKIM key 就认为"伪造必须破 RSA" | 要看真实邮件有没有真的用它签名 |
| 只统计 1 封邮件就写"全部由 Gmail 发出" | 必须 N 封唯一值统计（本案例 21/21） |
| 把结论写成"可冒充官方发信 → 可接管账号" | 越过证据边界，属编造 |
| 走平台 mitm 代理查 DNS / 收信 | 可能拿到污染答案或改写时延；DNS 与 SMTP 面一律 `--noproxy '*'` 直连 |
| `p=none` 当成已防护 | 只收集报告，不阻止投递（真实发信域 gmail.com 本身就是 p=none） |