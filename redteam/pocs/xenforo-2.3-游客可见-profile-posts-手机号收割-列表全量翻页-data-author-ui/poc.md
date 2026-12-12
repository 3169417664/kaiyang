#!/usr/bin/env python3
# -*- coding: utf-8 -*-
# XenForo 2.3 guest-visible profile-posts phone harvester (verified on 2.3.13)
import re, json, time, requests
from concurrent.futures import ThreadPoolExecutor

BASE = "https://www.elitetrader.com"
LIST = BASE + "/et/whats-new/profile-posts/1183609/page-{}"
UA = ("Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 "
      "(KHTML, like Gecko) Chrome/124.0 Safari/537.36")
NUM = re.compile(r"[+\d][\d\u00a0 .\-()]{6,}\d")
POS = re.compile(r"whatsapp|wechat|微信|telegram|skype|contact|call me|phone|tel|mobile|\bwa\b", re.I)
NEG = re.compile(r"price|\$|order|zip|year|account|#\d", re.I)


def norm(s):
    return re.sub(r"\D", "", s)


def text_of(html):
    t = re.sub(r"<script.*?</script>|<style.*?</style>", " ", html, flags=re.S)
    t = re.sub(r"<br\s*/?>|</p>|</div>|</article>", "\n", t)
    t = re.sub(r"<[^>]+>", " ", t)
    for a, b in (("&nbsp;", " "), ("&amp;", "&"), ("&#039;", "'"), ("&quot;", '"'),
                 ("&middot;", "."), ("&lt;", "<"), ("&gt;", ">")):
        t = t.replace(a, b)
    return re.sub(r"[ \t\u00a0]+", " ", t)


def parse(html):
    hits = []
    if 'data-logged-in="false"' not in html:
        pass  # 非游客视角也照常解析，只是记录标记
    for m in NUM.finditer(html):
        raw = m.group(0)
        d = norm(raw)
        if not (7 <= len(d) <= 15):
            continue
        a, b = max(0, m.start() - 1200), min(len(html), m.end() + 300)
        ctx = re.sub(r"\s+", " ", text_of(html[a:b])).strip()
        if NEG.search(ctx) and not POS.search(ctx):
            continue
        if not POS.search(ctx):
            continue
        authors = re.findall(r'data-author="([^"]+)"', html[:m.start()])
        uids = re.findall(r'/et/members/[^/"]+\.(\d+)/', html[max(0, m.start() - 4000):m.start()])
        hits.append({"digits": d, "raw": raw, "author": authors[-1] if authors else None,
                     "uid": uids[-1] if uids else None, "snippet": ctx[-500:]})
    return hits


def page(n, s):
    try:
        r = s.get(LIST.format(n), timeout=40)
        if r.status_code != 200:
            return n, r.status_code, []
        return n, 200, parse(r.text)
    except Exception as e:
        return n, repr(e), []


def main():
    s = requests.Session()
    s.headers.update({"User-Agent": UA, "Accept": "text/html,application/xhtml+xml"})
    allhits, fails = [], []
    with ThreadPoolExecutor(max_workers=12) as ex:
        for n, st, hits in ex.map(lambda n: page(n, s), range(1, 326)):
            if st != 200:
                fails.append((n, st))
            allhits += [{**h, "page": n} for h in hits]
    # dedup by digits
    uniq = {}
    for h in allhits:
        uniq.setdefault(h["digits"], h)
    for d, h in uniq.items():
        if h["uid"]:
            try:
                t = s.get(f"{BASE}/et/members/{h['uid']}/tooltip", timeout=30).text
                u = re.search(r'class="username[^"]*"[^>]*>([^<]+)<', t)
                loc = re.search(r'From\s*<a[^>]*>([^<]+)</a>', t)
                h["username"] = u.group(1).strip() if u else None
                h["location"] = loc.group(1).strip() if loc else None
            except Exception:
                pass
    json.dump({"hits": list(uniq.values()), "failed_pages": fails},
              open("xf_profile_phone_hits.json", "w", encoding="utf-8"),
              ensure_ascii=False, indent=2)
    print(f"pages=325 failed={len(fails)} unique_numbers={len(uniq)}")


if __name__ == "__main__":
    main()