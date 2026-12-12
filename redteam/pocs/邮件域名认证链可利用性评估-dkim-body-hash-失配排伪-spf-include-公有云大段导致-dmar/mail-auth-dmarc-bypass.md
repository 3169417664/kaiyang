# 邮件域名认证链可利用性评估：SPF include 公有云共享大段 → DMARC p=reject 失效

## 结论形态
DMARC 的 pass 条件 = 「对齐的 SPF pass **或** 对齐的 DKIM pass」。
当某域的 SPF 把发信权委托给 ESP，而 ESP 的 SPF 直接列出**公有云客户共享段**（/16、/18、/19）时，
这些段内任意租户的 IP 都会 `SPF=pass`；若该域 DMARC 未显式设 `aspf`（默认 relaxed），
信封域与 From 同域即算对齐 ⇒ **DMARC p=reject 被通过**。
攻击者在这类段内租一台云主机、自建 SMTP（无任何目标/ESP 凭据），
即可投递 `MAIL FROM:<noreply@<品牌子域>>` + `From: noreply@<品牌子域>` 的官方品牌钓鱼信。
若该域 DKIM 正文签名同时失效（见下 §6），收件方连第二道校验也没有。

## 1. 判定四步（顺序固定）
1. **DNS 取证**：目标子域的 TXT(SPF) + `_dmarc.<子域>` TXT。
2. **递归展开 SPF**：`include:` 逐层 dig，收集全部 `ip4:` / `ip6:` 段。
3. **RFC7208 求值**：对候选源 IP 计算 `check_host()`；必须同时跑一个**对照 IP**（公网随便一个不在段内的，如 8.8.8.8）得 `fail(-all)`，否则可能是求值器写错。
4. **段归属判定**：RDAP（`rdap.apnic.net/ip/<ip>`）+ 反查 PTR。
   - 通用 PTR（`ecs-*.compute.hwclouds-dns.com`、无 PTR）→ **云客户共享池**，任何租户可达 ⇒ 可利用；
   - 定制 PTR（如 `*control*.email.<esp>`）→ ESP 自有节点，他人拿不到 ⇒ 不可利用。
   - 特例：若段落在「云厂商自有 IP 池但按 /32 分配给 ESP」也要看 RDAP 的 startAddress-endAddress 粒度。

## 2. 本目标实测记录（原文，可对照）
```
service02.bitbaby.com      TXT  v=spf1 include:spf.email.engagelab.com -all
spf.email.engagelab.com    TXT  v=spf1 include:spf1.email.engagelab.com include:spf2.email.engagelab.com include:spf3.email.engagelab.com -all
spf1.email.engagelab.com   TXT  v=spf1 ip4:101.44.172.0/24 ip4:188.239.31.0/24 ip4:119.13.96.0/20
                                ip4:124.243.144.0/21 ip4:159.138.64.0/18 ip4:190.92.192.0/19
                                ip4:49.0.206.0/23 ip4:47.251.0.0/18 ip4:47.88.0.0/19 ip4:8.219.0.0/16 -all
spf3.email.engagelab.com   TXT  v=spf1 ip4:213.250.128.0/19 ip4:47.236.0.0/16 ip4:8.208.100.175 -all

_dmarc.service02.bitbaby.com      TXT  v=DMARC1;p=reject;ruf=mailto:dmarc@service02.bitbaby.com;rua=mailto:dmarc_report@service02.bitbaby.com
_dmarc.notifications.bitbaby.com  TXT  v=DMARC1;p=reject;ruf=mailto:dmarc@notifications.bitbaby.com;rua=mailto:dmarc_report@notifications.bitbaby.com
```
> 注意：两条 DMARC 都**没有** `adkim=` / `aspf=` ⇒ 默认 relaxed 对齐；这正是「SPF pass 即 DMARC pass」成立的原因。
> 若目标写了 `aspf=s`（strict），则信封域必须与 From 域**完全一致**（本例仍可满足，因为 From 也用同一子域）。

求值结果（本机复跑，python3 spf_eval.py <domain> <ip> 1.1.1.1）：
```
8.219.1.1        pass   命中 spf1.email.engagelab.com 的 ip4:8.219.0.0/16
47.236.1.1       pass   命中 spf3.email.engagelab.com 的 ip4:47.236.0.0/16
159.138.64.10    pass   命中 spf1.email.engagelab.com 的 ip4:159.138.64.0/18
213.250.128.10   pass   命中 spf3.email.engagelab.com 的 ip4:213.250.128.0/19
190.235.10.171   fail   -all 命中（对照）
8.8.8.8          fail   -all 命中（对照）
```
归属（RDAP + PTR）：
```
159.138.64.10  Huawei-HK-CLOUDS  HK  159.138.64.0-159.138.71.255
               PTR ecs-159-138-64-10.compute.hwclouds-dns.com      # 通用云主机 PTR
8.219.1.1      ASEPL-SG          SG  8.208.0.0-8.223.255.255
101.44.172.22  Huawei-Cloud-SG   101.44.160.0-101.44.175.255
               PTR *control*.email.<esp>                            # ESP 自有节点（对照）
```
⇒ 159.138.64.0/18、8.219.0.0/16、47.236.0.0/16、213.250.128.0/19 等是云租户共享段，
段内任何一台新开的云主机都在授权集内。

## 3. 求值器 spf_eval.py（零 Python 依赖，只调 dig）
```python
#!/usr/bin/env python3
# 用法: python3 spf_eval.py <sender-domain> <ip> [dns-server]
import ipaddress, subprocess, sys

NS = "1.1.1.1"

def _dig(name, rtype, ns=None):
    cmd = ["dig", "+short", "+time=5", "+tries=2", name, rtype, "@" + (ns or NS)]
    out = subprocess.run(cmd, capture_output=True, text=True, timeout=15).stdout
    return [l.strip().strip('"') for l in out.splitlines() if l.strip()]

def _spf_record(domain):
    for t in _dig(domain, "TXT"):
        s = t.replace('" "', "").replace('"', "").strip()
        if s.lower().startswith("v=spf1"):
            return s
    return None

def _a_record(name):
    return _dig(name, "A") + _dig(name, "AAAA")

def check_host(domain, ip, depth=0):
    if depth > 10:
        return "permerror", "include/redirect 嵌套过深"
    rec = _spf_record(domain)
    if rec is None:
        return "none", "%s 无 SPF 记录" % domain
    ipobj = ipaddress.ip_address(ip)
    redirect = None
    res_map = {"+": "pass", "-": "fail", "~": "softfail", "?": "neutral"}
    for tok in rec.split()[1:]:
        if tok.lower().startswith("redirect="):
            redirect = tok.split("=", 1)[1]; continue
        qual, body = "+", tok
        if body and body[0] in "+-~?":
            qual, body = body[0], body[1:]
        name, _, arg = body.partition(":")
        name = name.split("/")[0].lower()
        if name == "all":
            return res_map[qual], "%s 的 %s 命中 -> %s" % (domain, tok, res_map[qual])
        if name == "ip4" and ipobj.version == 4:
            if ipobj in ipaddress.ip_network(arg, strict=False):
                return res_map[qual], "%s 的 %s 命中 -> %s" % (domain, tok, res_map[qual])
            continue
        if name == "ip6" and ipobj.version == 6:
            if ipobj in ipaddress.ip_network(arg, strict=False):
                return res_map[qual], "%s 的 %s 命中 -> %s" % (domain, tok, res_map[qual])
            continue
        if name == "a":
            if ip in _a_record(arg or domain):
                return res_map[qual], "%s 的 %s 命中 -> %s" % (domain, tok, res_map[qual])
            continue
        if name == "include":
            sub, why = check_host(arg, ip, depth + 1)
            if sub == "pass":                       # RFC7208 4.6.4
                return "pass", "%s 的 include:%s -> pass（%s）" % (domain, arg, why)
            continue                                # 其它结果继续往下走
        if name in ("mx", "exists", "ptr"):
            raise NotImplementedError("机制 %s 未实现，请手工判定" % name)
    if redirect:
        sub, why = check_host(redirect, ip, depth + 1)
        return sub, "%s 的 redirect=%s -> %s（%s）" % (domain, redirect, sub, why)
    return "neutral", "%s 无匹配机制（隐含 ?all）" % domain

if __name__ == "__main__":
    print("spf  :", _spf_record(sys.argv[1]))
    print("eval :", check_host(sys.argv[1], sys.argv[2], 0) if False else
          check_host(sys.argv[1], sys.argv[2]))
```
（最后一行可简化为直接 `print("eval :", check_host(sys.argv[1], sys.argv[2]))`。）

## 4. 前置条件
- 只读阶段：能出 DNS 查询 + 能访问 `rdap.apnic.net`（或 `rdap.arin.net` / `rdap.db.ripe.net`）。
- 端到端坐实阶段（可选，通常需授权）：在授权段内取得一台云主机 + **出向 TCP/25 可用**。
  - 先自测 `timeout 5 bash -c 'echo >/dev/tcp/<目标MX>/25'`；
  - 多数分析机/云默认封 25（465/587 也常封），需另备跳板或直接用该云厂商的 25 出向白名单。

## 5. 常见失败原因 / 误判点
| 现象 | 原因 |
|---|---|
| 求值全 fail | 用错了域（信封域 vs From 域）；SPF 要按**信封 MAIL FROM 的域**求值 |
| 拿到本地递归的旧记录 | 没加 `@1.1.1.1`，被本地递归负缓存污染；一律直问权威 NS 或 1.1.1.1 |
| dig +short TXT 输出被拆成多段引号串 | 先做 `tr -d '"'` 再拼接，否则 include 解析失败 |
| RDAP 判成云共享池却拿不到机器 | 该段可能是厂商预留未放售；换同 SPF 里另一个段试 |
| 真投递被 550 / DMARC fail | ① MAIL FROM 与 From 域不一致（破坏对齐）；② 未设 `aspf=s` 时的 EMAIL From 与信封域不同；③ 出口 IP 落回 NAT 后的其它段 |
| 目标写了 `p=quarantine` / `p=none` | 也能伪造，只是处置强度不同；仍应记录，但严重度下调 |
| 段内 IP 是 ESP 定制 PTR | 那是 ESP 自有机房，外部拿不到 ⇒ 判不可利用（本类最重要的假阳性） |

## 6. DKIM 真伪判定（避免把收件侧改写当漏洞）
- `c=relaxed/simple` 的 simple 正文规范化对行尾极其敏感：先统计 CRLF/LF 计数确认存储未归一。
- 自算：simple = 去掉正文尾部所有 CRLF 后补单个 CRLF；relaxed = CRLF→LF、行尾空白删除、行内 WSP 压成单空格、删尾部空行。
- 四种变体（simple / relaxed / as-is / CRLF 归一）**都不等于** `bh=` 才算真失配。
- 头签名 VALID + body hash 失配 ⇒ 签名确由官方私钥签发，正文在签名后被改（常见：ESP 注入 track/unsubscribe 链接、CTE 重编码）。
- `dkimpy` 复核：`python -c "import dkim;print(dkim.verify(open('m.eml','rb').read()))"`；取信建议零鉴权触发接口 + 临时邮箱，并用 `/download` 与 `/sources/{id}` 两路逐字节对照，确认存储没改写。

## 7. 命令行速查
```bash
dig +short TXT <域> @1.1.1.1
dig +short TXT _dmarc.<域> @1.1.1.1
dig +short TXT spf.email.<esp> @1.1.1.1        # 逐层 include
dig +short -x <ip> @1.1.1.1                    # 定制 PTR vs 云默认
curl -s https://rdap.apnic.net/ip/<ip> | jq '{name,country,startAddress,endAddress}'
python3 spf_eval.py <域> <ip> 1.1.1.1
timeout 5 bash -c 'echo >/dev/tcp/<mx>/25' && echo "25 出向可用"
```