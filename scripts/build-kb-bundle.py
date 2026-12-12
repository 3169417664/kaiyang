#!/usr/bin/env python3
"""把 ARTEX knowledge.db + pocs 打成 bundle.jsonl（随 Release 分发）。

用法: python3 scripts/build-kb-bundle.py --db <knowledge.db> --pocs <pocs> -o out/bundle.jsonl
"""
import argparse, base64, json, os

def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--db", required=True)
    ap.add_argument("--pocs", required=True)
    ap.add_argument("-o", "--out", required=True)
    ap.add_argument("--limit", type=int, default=0)
    a = ap.parse_args()
    import sqlite3
    c = sqlite3.connect("file:" + a.db.replace("\\", "/") + "?mode=ro", uri=True)
    q = ("select code,title,kind,category,cve,component,versions,severity,language,"
         "source_url,description,usage,content,path,verified,verified_note,tags from poc order by id")
    if a.limit:
        q += f" limit {a.limit}"
    n = files = 0
    os.makedirs(os.path.dirname(a.out) or ".", exist_ok=True)
    with open(a.out, "w", encoding="utf-8") as f:
        for r in c.execute(q):
            (code,title,kind,cat,cve,comp,vers,sev,lang,url,desc,usage,content,path,ver,note,tags) = r
            if not title:
                continue
            body = content or ""
            d = os.path.join(a.pocs, code or "")
            if code and os.path.isdir(d):
                for name in sorted(os.listdir(d)):
                    p = os.path.join(d, name)
                    if not os.path.isfile(p):
                        continue
                    try:
                        raw = open(p, "rb").read()[:256*1024]
                        txt = raw.decode("utf-8", "replace")
                    except OSError:
                        continue
                    body += f"\n\n### 附件 {name}\n```\n{txt}\n```\n"
                    files += 1
            rec = {
                "code": code or "", "title": title, "kind": kind or "", "category": cat or "",
                "cve": cve or "", "component": comp or "", "versions": vers or "",
                "severity": sev or "", "language": lang or "", "source_url": url or "",
                "description": desc or "", "usage": usage or "", "content": body,
                "path": path or "", "verified": bool(ver), "verified_note": note or "",
                "tags": tags or "", "license": "artex-verbatim",
            }
            f.write(json.dumps(rec, ensure_ascii=False) + "\n")
            n += 1
            if n % 500 == 0:
                print(f"… {n}", flush=True)
    print(f"done records={n} attachments={files} bytes={os.path.getsize(a.out)}")

if __name__ == "__main__":
    main()
