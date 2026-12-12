#!/usr/bin/env python3
# usage: python cc_member_lookup.py CC-MAIN-2026-39 cityarrowtower.com
# output: JSON {collection, domain, surt, member, offset, length, first_key, last_key, hits}
import sys, json, subprocess, gzip, time

UA = "Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0 Safari/537.36"
BASE = "https://data.commoncrawl.org/cc-index/collections/%s/indexes"

def get(url, start=None, length=None, tries=5, timeout=90):
    for i in range(tries):
        cmd = ["curl", "-sS", "--tlsv1.2", "--tls-max", "1.2", "--http1.1", "-A", UA, "-m", str(timeout)]
        if start is not None:
            cmd += ["-r", "%d-%d" % (start, start + length - 1)]
        cmd.append(url)
        p = subprocess.run(cmd, capture_output=True)
        if p.returncode == 0 and p.stdout:
            return p.stdout
        time.sleep(1 + i)
    raise RuntimeError("fetch failed: %s @%s" % (url, start))

def size(url):
    p = subprocess.run(["curl", "-sSI", "--tlsv1.2", "--tls-max", "1.2", "--http1.1", "-A", UA, "-m", "60", url],
                       capture_output=True, text=True)
    for line in p.stdout.splitlines():
        if line.lower().startswith("content-length:"):
            return int(line.split(":")[1].strip())
    raise RuntimeError("no content-length: " + p.stdout[:300])

def key_at(url, off):
    """first complete line key at/after off"""
    data = get(url, off, 16384)
    i = data.find(b"\n")
    if i < 0:
        return None
    line = data[i + 1:].split(b"\n")[0]
    return line.split(b" ")[0].decode("utf-8", "replace")

def surt(domain):
    return "com," + ".".join(reversed(domain.split("."))) + ")" if domain.endswith(".com") else ",".join(reversed(domain.split("."))) + ")"

def main(coll, domain):
    idx = BASE % coll + "/cluster.idx"
    n = size(idx)
    target = surt(domain)
    lo, hi = 0, n - 1
    while hi - lo > 8192:
        mid = (lo + hi) // 2
        k = key_at(idx, mid)
        if k is None:
            break
        if k <= target:
            lo = mid
        else:
            hi = mid
    start = max(0, lo - 65536)
    chunk = get(idx, start, 196608)
    lines = chunk.split(b"\n")[1:]  # drop partial first line
    hit = None
    for l in lines:
        if not l.strip():
            continue
        k = l.split(b" ")[0].decode("utf-8", "replace")
        if k <= target:
            hit = l
        else:
            break
    if hit is None:
        print(json.dumps({"collection": coll, "domain": domain, "surt": target, "error": "no anchor line"}, ensure_ascii=False))
        return
    fn, off, ln = hit.split(b"\t")[1].decode(), int(hit.split(b"\t")[2]), int(hit.split(b"\t")[3])
    blob = get("https://data.commoncrawl.org/" + fn, off, ln)
    text = gzip.decompress(blob).decode("utf-8", "replace")
    rows = [r for r in text.splitlines() if r.strip()]
    hits = [r for r in rows if domain.split(".")[0].lower() in r.lower()]
    print(json.dumps({"collection": coll, "domain": domain, "surt": target, "member": fn,
                      "offset": off, "length": ln, "lines": len(rows),
                      "first_key": rows[0].split(" ")[0], "last_key": rows[-1].split(" ")[0],
                      "hits": len(hits), "hit_samples": hits[:3]}, ensure_ascii=False))

if __name__ == "__main__":
    main(sys.argv[1], sys.argv[2])