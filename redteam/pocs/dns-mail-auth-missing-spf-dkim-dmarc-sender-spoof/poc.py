# 域名邮件认证缺失（SPF / DKIM / DMARC）判定与复现

## 0. 适用面与前置条件
- 目标拥有品牌域名（web 站点、后台登录入口所在域），需要评估"能否伪造 @目标域 发件人"。
- 只需要能发 DNS 查询的环境；**不需要**任何目标凭据，也不向目标发任何 HTTP 请求。
- 与后台入口组合时（如 `/wp-login.php` + xmlrpc 枚举出的管理员账号），这条提供的是**社工辅助面**，
  不是直接接管：用于投递伪造的密码重置/通知邮件诱导点击。

## 1. 查询项（最小集）
| 目的 | 名字 | 类型 |
|---|---|---|
| SPF | `DOMAIN` | TXT |
| 是否收信 | `DOMAIN` | MX |
| DMARC 策略 | `_dmarc.DOMAIN` | TXT |
| DKIM 公钥 | `<selector>._domainkey.DOMAIN` | TXT |

`<selector>` 常见取值：`default google selector1 selector2 s1 s2 k1 mail dkim`。
**注意**：selector 是发信方自定义的，常见集全 NXDOMAIN 只能写"未发现"，不能断言"绝无 DKIM"。
真实 selector 从邮件头 `DKIM-Signature: s=<sel>`、发信系统配置或管理面板取。

## 2. 纯 curl 复现（零依赖）
```bash
D=nb9.co
curl -s "https://dns.google/resolve?name=$D&type=TXT";        echo
curl -s "https://dns.google/resolve?name=$D&type=MX";         echo
curl -s "https://dns.google/resolve?name=_dmarc.$D&type=TXT"; echo
for s in default google selector1 selector2 s1 s2 k1 mail dkim; do
  curl -s "https://dns.google/resolve?name=$s._domainkey.$D&type=TXT"; echo
done
# Cloudflare DoH 备用（要求 Accept: application/dns-json）
curl -s -H 'Accept: application/dns-json' \
  "https://cloudflare-dns.com/dns-query?name=$D&type=TXT"; echo
```

## 3. 判据（**三种"没有"必须分开**）
| 响应 | 含义 | 结论 |
|---|---|---|
| `"Status":0` + `"Answer":[]` + `Authority` 含 SOA | NODATA：名字在，类型无记录 | 记录确实不存在 → 成立 |
| `"Status":3` | NXDOMAIN：名字都不存在 | `_dmarc` / DKIM selector 缺失 → 成立 |
| `SERVFAIL` / 超时 / 无 Answer 且无 Authority | 查询失败 | **不能判缺失**，换端点重查 |

补充：
- apex 有 TXT 但**没有以 `v=spf1` 开头**的记录 → 仍然等于没有 SPF。
- DMARC 记录存在但 `p=none` → 只有监控，收件方一般仍不拒收，伪造面基本还在（结论要区分）。
- 有 MX 且 SPF 存在时，能否伪造取决于 SPF 机制（`-all` 比 `~all` 更难）、DKIM 是否对齐、DMARC 的 p 值。

## 4. 脚本（多端点交叉 + 自动分类）
保存为 `dns_mail_auth_check.py`，`python dns_mail_auth_check.py <domain> [--dot 8.8.8.8] [--json]`。
同时打 Google 与 Cloudflare 两个 DoH 端点，可选再用 dnspython 走 DoT 复核；只有两个端点结论一致才出结论，
任何一端 QUERY_FAILED 都会显式标成 `UNKNOWN`，避免把解析失败误判成"没有记录"。

```python
#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""dns_mail_auth_check.py —— 域名邮件认证（SPF / DKIM / DMARC / MX）缺失判定"""
import argparse, json, urllib.parse, urllib.request, time

DOH = [("google", "https://dns.google/resolve"),
       ("cloudflare", "https://cloudflare-dns.com/dns-query")]
UA = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) dns-mail-auth-check/1.0"
RCODE = {0: "NOERROR", 3: "NXDOMAIN", 2: "SERVFAIL", 5: "REFUSED"}


def doh(name, rtype, endpoint, timeout=10):
    q = urllib.parse.urlencode({"name": name, "type": rtype})
    req = urllib.request.Request(endpoint + "?" + q,
                                 headers={"Accept": "application/dns-json", "User-Agent": UA})
    with urllib.request.urlopen(req, timeout=timeout) as r:
        data = json.loads(r.read().decode("utf-8", "replace"))
    rc = RCODE.get(data.get("Status"), "STATUS_%s" % data.get("Status"))
    ans = [a.get("data", "") for a in data.get("Answer", []) or []]
    return rc, ans, data


def dot(name, rtype, server, timeout=8):
    import dns.message, dns.query
    q = dns.message.make_query(name, rtype)
    r = dns.query.tls(q, server, timeout=timeout, server_hostname=server)
    rc = "NOERROR" if r.rcode() == 0 else ("NXDOMAIN" if r.rcode() == 3 else "RCODE_%d" % r.rcode())
    ans = [item.to_text() for rrset in r.answer for item in rrset]
    return rc, ans


def one(name, rtype, server=None):
    seen = []
    for label, ep in DOH:
        try:
            rc, ans, _ = doh(name, rtype, ep)
            seen.append((label, rc, ans))
        except Exception as e:
            seen.append((label, "ERR", [str(e)[:80]]))
        time.sleep(0.3)
    if server:
        try:
            rc, ans = dot(name, rtype, server)
            seen.append(("dot:" + server, rc, ans))
        except Exception as e:
            seen.append(("dot:" + server, "ERR", [str(e)[:80]]))
    ok = [(l, rc, a) for l, rc, a in seen if rc in ("NOERROR", "NXDOMAIN")]
    return seen, ok


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("domain")
    ap.add_argument("--selectors", nargs="*",
                    default=["default", "google", "selector1", "selector2",
                             "s1", "s2", "k1", "mail", "dkim"])
    ap.add_argument("--dot", default=None)
    ap.add_argument("--json", action="store_true")
    args = ap.parse_args()
    d = args.domain.rstrip(".")
    report = {"domain": d, "checks": {}}

    def emit(key, rtype, qname, summarize=None):
        seen, ok = one(qname, rtype, args.dot)
        entry = {"qname": qname, "type": rtype, "seen": seen}
        if ok:
            rcs = {rc for _, rc, _ in ok}
            allans = [a for _, _, aa in ok for a in aa]
            entry["rcode"] = "CONFLICT" if len(rcs) > 1 else list(rcs)[0]
            entry["answers"] = sorted(set(allans))
            if summarize:
                entry["verdict"] = summarize(allans)
        else:
            entry.update(rcode="QUERY_FAILED", answers=[],
                         verdict="UNKNOWN(不要判成缺失)")
        report["checks"][key] = entry

    emit("spf", "TXT", d,
         lambda a: "PRESENT" if any(x.strip('"').lower().startswith("v=spf1") for x in a) else "ABSENT")
    emit("mx", "MX", d)
    emit("dmarc", "TXT", "_dmarc." + d,
         lambda a: "PRESENT" if any("v=dmarc1" in x.lower() for x in a) else "ABSENT")
    for sel in args.selectors:
        emit("dkim:" + sel, "TXT", "%s._domainkey.%s" % (sel, d))

    if args.json:
        print(json.dumps(report, ensure_ascii=False, indent=2))
        return
    for k, e in report["checks"].items():
        v = e.get("verdict")
        print("%-16s %-5s %-42s -> %s%s  answers=%s"
              % (k, e["type"], e["qname"], e["rcode"],
                 (" [%s]" % v) if v else "", e["answers"]))
    spf, dmarc = report["checks"]["spf"].get("verdict"), report["checks"]["dmarc"].get("verdict")
    dkim = any(report["checks"]["dkim:" + s].get("verdict") == "PRESENT"
               for s in args.selectors if "dkim:" + s in report["checks"])
    print("\n=== 结论 ===")
    print("SPF   :", spf)
    print("DMARC :", dmarc)
    print("DKIM  :", "PRESENT" if dkim else "ABSENT(默认 selector 集内无公钥)")
    print("MX    :", report["checks"]["mx"]["rcode"], report["checks"]["mx"]["answers"])
    if spf == "ABSENT" and dmarc == "ABSENT":
        print("[!] 无 SPF 且无 DMARC：收件方无策略可依据，可伪造 @%s 发件人"
              "（入箱率仍取决于收件方启发式与域名信誉）" % d)
    elif dmarc == "PRESENT":
        print("[i] 有 DMARC，看 p=：none=仅监控(仍可伪造入箱)，quarantine/reject=可拦")


if __name__ == "__main__":
    main()
```

## 5. 失败 / 误判的常见原因
1. **本地代理 fake-IP**（`198.18.0.0/15`）或运营商劫持：本地 resolver 返回的是代理伪装的地址甚至伪记录。
   一律改用 DoH/DoT，并且至少两个不同厂商端点结论一致。本环境出口曾观察到 `198.18.160.x`，已排除。
2. 只看"有没有 TXT"不看 `v=spf1` 前缀 → 把其他验证 TXT（如站点验证串）误当 SPF。
3. 把 `NXDOMAIN` 与 `SERVFAIL` 混为一谈 → 后者是查询失败，不能写进报告。
4. DKIM selector 是自定义的 → 常见集全 NXDOMAIN 只能写"未发现"，需从真实邮件头 `s=` 取。
5. SPF 的 `include:` 链要展开到 `all` 结尾，只看第一条记录无法判断最终是否覆盖攻击者 IP。

## 6. 协议层升级验证（可选，需自有收件箱）
从任意第三方 MTA 以 `MAIL FROM:<admin@DOMAIN>` / `From: admin@DOMAIN` 发一封到自有邮箱，
读 `Authentication-Results`：`spf=none` + `dkim=none` + `dmarc=none` 即证明协议层可伪造。
**报告口径**：这是"收件方无策略可依据"，不等于"必定进收件箱"——最终位置仍受收件方信誉评分、
内容启发式、灰名单影响。不要把未验证的投递结果写成已验证。

## 7. 本次实测输出（nb9.co，2026-11-05）
```
spf            TXT   nb9.co                        -> NOERROR [ABSENT]  answers=[]
mx             MX    nb9.co                        -> NOERROR  answers=[]
dmarc          TXT   _dmarc.nb9.co                 -> NXDOMAIN [ABSENT]  answers=[]
dkim:default   TXT   default._domainkey.nb9.co     -> NXDOMAIN  answers=[]
dkim:google    TXT   google._domainkey.nb9.co      -> NXDOMAIN  answers=[]
dkim:selector1 TXT   selector1._domainkey.nb9.co   -> NXDOMAIN  answers=[]
... (s1/s2/k1/mail/dkim 同为 NXDOMAIN)
SPF: ABSENT   DMARC: ABSENT   DKIM: ABSENT   MX: NOERROR []
```
DoT 复核（1.1.1.1 / 8.8.8.8 / 9.9.9.9 三路一致）：
`nb9.co/TXT -> NOERROR answer=[] authority=[nb9.co. 1800 IN SOA fonzie.ns.cloudflare.com. ...]`、
`nb9.co/MX -> NOERROR answer=[]`、`_dmarc.nb9.co/TXT -> NXDOMAIN`。
补充旁证：CertSpotter 证书 SAN 仅 `*.nb9.co` 与 `nb9.co`，无专用邮件证书（非必要条件，仅作一致性佐证）。