#!/usr/bin/env python3
# smap-extract.py —— source map 榨取三件套
# 用法: python3 smap-extract.py myapp.js.map [关键字...]
import json, re, sys, collections

path = sys.argv[1]
d = json.load(open(path))
S, C = d.get('sources', []), d.get('sourcesContent', [])
print(f"[*] sources={len(S)} contents={len(C)}")
own = [k for k in S if '/node_modules/' not in k]
print(f"[*] app sources={len(own)}")

m = {k: (C[i] if i < len(C) and C[i] else '') for i, k in enumerate(S)}

# ---- 1) 配置文件与 API 基址 ----
for k in own:
    if re.search(r'config|env|setting', k, re.I):
        c = m[k]
        for u in set(re.findall(r'https?://[A-Za-z0-9.\-]+(?::\d+)?[^\s"\'`)]*', c)):
            print(f"[url] {k.split('sources/')[-1]} -> {u}")

# ---- 2) 后端契约聚类：<base> + "<path>" ----
pairs = collections.Counter()
for k in own:
    c = m[k]
    for mt in re.finditer(r'["\']/?((?:(?:en|es|api|v\d)/)?[A-Za-z0-9_]+/[A-Za-z0-9_]+)["\']', c):
        p = mt.group(1)
        parts = p.split('/')
        pairs[(parts[-2], parts[-1])] += 1
print(f"[*] distinct Controller/Method = {len(pairs)}, controllers = {len({a for a, b in pairs})}")
writeish = sorted({f"{a}/{b}" for a, b in pairs
                   if re.match(r'(Save|Update|Insert|Delete|Reset|Change|Create|Approve|Pay|Close|Eliminate|Upload|Lock|Unlock)', b)})
print(f"[*] write-class methods = {len(writeish)}")
for x in writeish[:40]:
    print("    ", x)

# ---- 3) 密钥正则 + 上下文（人工复核后再实调） ----
pat = re.compile(r'(eyJ[A-Za-z0-9_\-]{20,}|AIza[0-9A-Za-z_\-]{30,}|AKIA[0-9A-Z]{16}|'
                 r'sk_live_[A-Za-z0-9]{10,}|ghp_[A-Za-z0-9]{36}|xox[baprs]-[A-Za-z0-9\-]{10,}|'
                 r'-----BEGIN [A-Z ]+PRIVATE KEY-----)')
for k in own:
    for mt in pat.finditer(m[k]):
        s = m[k][max(0, mt.start()-120):mt.end()+80].replace('\n', ' ')
        print(f"[secret] {k.split('sources/')[-1]} :: {mt.group(0)[:40]} ... {s[:200]}")
# 注释块里也常藏 dev 配置（one_api_key / smtp / 内网地址），单独扫
for k in own:
    for mt in re.finditer(r'(?i)(one_api_key|one_app_id|api_key|apikey|secret|token|password)\s*[:=]\s*["\'][^"\']{6,}["\']', m[k]):
        print(f"[kv] {k.split('sources/')[-1]} :: {mt.group(0)[:120]}")
# 内网/旧环境地址
for k in own:
    for u in set(re.findall(r'https?://(?:localhost|127\.0\.0\.1|10\.|192\.168\.|172\.(?:1[6-9]|2\d|3[01])\.)[^\s"\'`)]*', m[k])):
        print(f"[internal] {k.split('sources/')[-1]} -> {u}")