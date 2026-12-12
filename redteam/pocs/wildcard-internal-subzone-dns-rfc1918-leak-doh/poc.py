#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
wildcard_internal_dns_check.py
判定「公网权威 DNS 上的 *.internal.<env>.<tenant-zone> 是否为泛解析」
以及「泛解析结果是否泄露 RFC1918 / CGNAT / link-local 内网地址」。

用法:
    python wildcard_internal_dns_check.py internal.ams-prod.finboxgcp.example.com
    python wildcard_internal_dns_check.py internal.qzone.example.com --labels traefik,grafana,argocd --probe
    python wildcard_internal_dns_check.py internal.qzone.example.com --type CNAME

依赖: 仅标准库（urllib / ipaddress / socket）。
注意: 必须走 DoH；本机存在 TUN/全局代理或 fake-IP DNS 时，系统 resolver 会返回 198.18.x 假地址。
"""

import argparse
import ipaddress
import json
import random
import socket
import string
import sys
import urllib.parse
import urllib.request

DOH = {
    "google": "https://dns.google/resolve",
    "cloudflare": "https://cloudflare-dns.com/dns-query",
}
HDRS = {
    "Accept": "application/dns-json",
    "User-Agent": "Mozilla/5.0 (Windows NT 10.0; Win64; x64)",
}

# 私有 / 不可路由段（含 CGNAT 与 link-local）
PRIVATE_NETS = [ipaddress.ip_network(n) for n in (
    "10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16",
    "100.64.0.0/10", "169.254.0.0/16", "127.0.0.0/8",
    "fc00::/7", "fe80::/10", "::1/128",
)]
TYPE_MAP = {"A": 1, "AAAA": 28, "CNAME": 5, "TXT": 16, "NS": 2, "SOA": 6}


def doh_query(name, rtype="A", provider="google", timeout=15):
    """单次 DoH 查询，返回解析后的 JSON dict。"""
    url = DOH[provider] + "?" + urllib.parse.urlencode({"name": name, "type": rtype})
    req = urllib.request.Request(url, headers=HDRS)
    with urllib.request.urlopen(req, timeout=timeout) as r:
        return json.loads(r.read().decode("utf-8", "replace"))


def answer_data(resp, rtype="A"):
    """抽出指定类型的 Answer 值（去尾点，CNAME 保留主机名）。"""
    want = TYPE_MAP.get(rtype, 1)
    out = []
    for a in resp.get("Answer", []) or []:
        if a.get("type") == want:
            v = str(a.get("data", ""))
            out.append(v[:-1] if v.endswith(".") else v)
    return out


def classify(ip):
    """返回该 IP 命中的私有网段字符串；公网地址返回 None。"""
    try:
        addr = ipaddress.ip_address(ip)
    except ValueError:
        return None
    for net in PRIVATE_NETS:
        if addr.version == net.version and addr in net:
            return str(net)
    return None


def rand_label(n=8):
    return "".join(random.choice(string.ascii_lowercase + string.digits) for _ in range(n))


def probe_tcp(host, port=443, timeout=6):
    """从当前出口尝试 TCP 连接；返回 (结果, 耗时秒)。
    结果: 'open' / 'refused' / 'timeout' / 'error:...'"""
    import time
    t0 = time.time()
    try:
        s = socket.create_connection((host, port), timeout=timeout)
        s.close()
        return "open", round(time.time() - t0, 2)
    except socket.timeout:
        return "timeout", round(time.time() - t0, 2)
    except ConnectionRefusedError:
        return "refused", round(time.time() - t0, 2)
    except OSError as e:
        return "error:%s" % e.__class__.__name__, round(time.time() - t0, 2)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("subzone", help="待测子区，如 internal.ams-prod.finboxgcp.example.com")
    ap.add_argument("--type", default="A", choices=list(TYPE_MAP))
    ap.add_argument("--labels", default="", help="逗号分隔的真实标签（可选，用于对比是否与随机标签同答案）")
    ap.add_argument("--probe", action="store_true", help="对解析出的私有地址做 TCP 连通性验证")
    ap.add_argument("--port", type=int, default=443)
    ap.add_argument("--rounds", type=int, default=3, help="随机标签数量")
    args = ap.parse_args()

    zone = args.subzone.strip(".")
    print("[*] 目标子区: %s   记录类型: %s" % (zone, args.type))

    samples = []
    for _ in range(args.rounds):
        label = rand_label()
        fqdn = "%s.%s" % (label, zone)
        for provider in ("google", "cloudflare"):
            try:
                resp = doh_query(fqdn, args.type, provider)
            except Exception as e:
                print("    [%s] %-45s ERROR %s" % (provider, fqdn, e))
                continue
            ans = answer_data(resp, args.type)
            print("    [%s] %-45s Status=%s Answer=%s" % (
                provider, fqdn, resp.get("Status"), ans if ans else "[]"))
            if ans:
                samples.append((provider, tuple(sorted(ans))))

    if not samples:
        print("\n[-] 随机标签均无 Answer（NXDOMAIN / NODATA）⇒ 该子区不是泛解析，本条不成立。")
        return

    distinct = set(s[1] for s in samples)
    print("\n[*] 随机标签答案去重后: %s" % (distinct,))
    if len(distinct) > 1:
        print("[?] 不同随机标签答案不一致 ⇒ 不是稳定泛解析（可能 anycast/CDN），需人工复核后再下结论。")

    verdict_private = False
    for _, ans in samples:
        for v in ans:
            net = classify(v)
            if net:
                verdict_private = True
                print("[+] 私有地址命中: %-18s (%s)" % (v, net))
        # CNAME 链可能指向公网
        if args.type == "A" and not any(classify(v) for v in ans):
            print("[!] 答案为公网地址（如 CDN 边缘 / 198.18 假 IP）⇒ 只是通配到公网，不构成内网泄露。")

    # 对比真实标签：答案相同 => 整区通配，无法据此确认服务存在
    if args.labels:
        print("\n[*] 真实标签对比（用于判断能否用标签推断服务存在性）:")
        for lb in [x.strip() for x in args.labels.split(",") if x.strip()]:
            fqdn = "%s.%s" % (lb, zone)
            try:
                resp = doh_query(fqdn, args.type, "google")
                ans = tuple(sorted(answer_data(resp, args.type)))
            except Exception as e:
                print("    %-45s ERROR %s" % (fqdn, e))
                continue
            same = ans in distinct
            print("    %-45s Answer=%-24s %s" % (
                fqdn, list(ans) if ans else "[]",
                "与随机标签相同 => 是通配，标签不代表真实服务" if same else "与随机标签不同 => 该标签是独立记录"))

    if args.probe and verdict_private:
        print("\n[*] 从当前出口直连私有地址（期望 timeout；open/refused 都说明判断有误）:")
        seen = set()
        for _, ans in samples:
            for v in ans:
                if classify(v) and v not in seen:
                    seen.add(v)
                    for port in {args.port, 8080}:
                        res, cost = probe_tcp(v, port, timeout=6)
                        print("    %-18s:%-5d %-8s %.2fs" % (v, port, res, cost))

    print("\n=== 结论 ===")
    if verdict_private:
        print("[VULN] 泛解析成立且返回 RFC1918/私网地址：公网可零凭据读取内网网段，"
              "可作 SSRF / Host 头伪造 / 端口探测目标。")
    else:
        print("[INFO] 存在通配解析，但答案不是私网地址，不构成内网信息泄露。")


if __name__ == "__main__":
    try:
        main()
    except KeyboardInterrupt:
        sys.exit(130)