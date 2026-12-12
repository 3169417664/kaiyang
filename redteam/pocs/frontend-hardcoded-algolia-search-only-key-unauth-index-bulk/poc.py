#!/usr/bin/env python3
# Algolia search-only key 未授权索引枚举 + 分桶批量导出
# 用法:
#   python3 algolia_searchkey_unauth_dump.py probe  <APPID> <KEY> <INDEX> [...]
#   python3 algolia_searchkey_unauth_dump.py dump   <APPID> <KEY> <INDEX> <CUT_FIELD> [OUT.jsonl]
# 例:
#   python3 algolia_searchkey_unauth_dump.py probe X9RG52M4OJ <KEY> prod_Users prod_Instruments
#   python3 algolia_searchkey_unauth_dump.py dump  X9RG52M4OJ <KEY> prod_Users numOfFollowers out.jsonl
import sys, json, time, urllib.request, urllib.error

def call(appid, key, body):
    url = f"https://{appid}-dsn.algolia.net/1/indexes/*/queries"
    req = urllib.request.Request(url, data=json.dumps(body).encode(), method="POST", headers={
        "X-Algolia-Application-Id": appid,
        "X-Algolia-API-Key": key,
        "Content-Type": "application/json",
    })
    with urllib.request.urlopen(req, timeout=30) as r:
        return json.loads(r.read())

def search(appid, key, index, params):
    return call(appid, key, {"requests": [{"indexName": index, "params": params}]})["results"][0]

def probe(appid, key, indexes):
    for idx in indexes:
        try:
            r = search(appid, key, idx, "query=&hitsPerPage=1")
            hit = (r.get("hits") or [{}])[0]
            print(f"[+] {idx}: nbHits={r.get('nbHits')} fields={sorted(hit.keys())}")
        except urllib.error.HTTPError as e:
            print(f"[-] {idx}: HTTP {e.code} {e.read()[:200]!r}")

def bucket_nb(appid, key, index, filt, numeric):
    parts = []
    if filt:    parts.append(f"filters={filt}")
    if numeric: parts.append(f"numericFilters={numeric}")
    p = "query=&hitsPerPage=0" + ("&" + "&".join(parts) if parts else "")
    return search(appid, key, index, p).get("nbHits", 0)

def split_buckets(appid, key, index, field):
    """按数值字段二分，产出 nbHits<1000 的 (numericFilter) 桶"""
    lo, hi = 0, bucket_nb(appid, key, index, None, f"{field}>=0")
    stack, out = [(lo, hi)], []
    while stack:
        a, b = stack.pop()
        n = bucket_nb(appid, key, index, None, f"{field}>={a} AND {field}<{b}" if b else f"{field}>={a}")
        if n < 1000:
            out.append(f"{field}>={a}" + (f" AND {field}<{b}" if b else ""))
            print(f"[bucket] {field}[{a},{b}) nbHits={n}")
        else:
            mid = (a + b) // 2 if b else max(a + 1, n // 2)
            stack += [(a, mid), (mid, b)]
        time.sleep(0.15)
    return out

def dump(appid, key, index, field, outfile):
    seen, total = set(), 0
    for filt in split_buckets(appid, key, index, field):
        page = 0
        while True:
            p = f"query=&hitsPerPage=1000&page={page}&numericFilters={filt}"
            try:
                r = search(appid, key, index, p)
            except urllib.error.HTTPError as e:
                print(f"[!] page err {e.code}: {e.read()[:160]!r}"); break
            hits = r.get("hits", [])
            if not hits: break
            with open(outfile, "a", encoding="utf-8") as f:
                for h in hits:
                    oid = h.get("objectID")
                    if oid in seen: continue
                    seen.add(oid); total += 1
                    f.write(json.dumps(h, ensure_ascii=False) + "\n")
            print(f"[{filt}] page={page} +{len(hits)} total={total}")
            if (page + 1) * 1000 >= r.get("nbHits", 0): break
            page += 1
            time.sleep(0.2)
    print(f"[done] unique={total} -> {outfile}")

if __name__ == "__main__":
    mode = sys.argv[1]
    if mode == "probe":
        probe(sys.argv[2], sys.argv[3], sys.argv[4:])
    else:
        dump(sys.argv[2], sys.argv[3], sys.argv[4], sys.argv[5],
             sys.argv[6] if len(sys.argv) > 6 else "algolia_dump.jsonl")