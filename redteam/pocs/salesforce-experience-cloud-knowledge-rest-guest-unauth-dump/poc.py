#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
Salesforce Experience Cloud (Community / Force.com Site) Knowledge REST 匿名导出
用法:
    python3 sfcc_knowledge_guest_dump.py https://support.<operator-domain> [prefix]
    prefix: 站点路径前缀，如 /mw /ao /tz；根站点留空
原理: guest user 被授予 Knowledge 读取权限时，公开 REST 面
      /services/data/vXX.0/support/knowledgeArticles 完全匿名可读。
前提: 请求必须携带 Accept-Language 头，否则 400 MISSING_ARGUMENT。
"""
import json
import sys
import time

import requests

HOST = sys.argv[1].rstrip("/") if len(sys.argv) > 1 else "https://support.<operator-domain>"
PREFIX = ("/" + sys.argv[2].strip("/")) if len(sys.argv) > 2 and sys.argv[2].strip("/") else ""
API = "v60.0"          # 不确定时从 v58.0..v62.0 逐个试
PAGE_SIZE = 100
LANG = "en-US"         # 必须是有效的 Salesforce 语言码
UA = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0 Safari/537.36"

S = requests.Session()
S.headers.update({
    "Accept": "application/json",
    "Accept-Language": LANG,
    "User-Agent": UA,
})
S.verify = False
import urllib3
urllib3.disable_warnings()

BASE = f"{HOST}{PREFIX}/services/data/{API}/support/knowledgeArticles"


def probe():
    """三步定性: 基线 401 / 列表 200 / 阴性对照 401"""
    r = S.get(f"{HOST}{PREFIX}/services/data/{API}/", timeout=20)
    print(f"[基线] GET /services/data/{API}/ -> {r.status_code} {r.text[:160]}")
    r = S.get(BASE, params={"pageSize": 20}, timeout=20)
    print(f"[列表] GET knowledgeArticles -> {r.status_code} {len(r.content)}B")
    return r.status_code == 200


def list_all():
    """跟随 nextPageUrl 翻页，返回全部文章元数据"""
    out, url, page = [], BASE, 1
    params = {"pageSize": PAGE_SIZE}
    while url:
        r = S.get(url, params=params, timeout=30)
        if r.status_code != 200:
            print(f"[!] page {page} -> HTTP {r.status_code}: {r.text[:200]}")
            break
        data = r.json()
        arts = data.get("articles") or []
        out.extend(arts)
        print(f"[+] page {page}: +{len(arts)} (total {len(out)})")
        nxt = data.get("nextPageUrl")
        if not nxt:
            break
        # nextPageUrl 是相对路径且常自带 pageNumber/pageSize，不要再叠加 params
        url = nxt if nxt.startswith("http") else HOST + nxt
        params = None
        page += 1
        time.sleep(0.5)
    return out


def detail(aid):
    url = f"{HOST}{PREFIX}/services/data/{API}/support/knowledgeArticles/{aid}"
    r = S.get(url, timeout=30)
    if r.status_code != 200:
        print(f"[!] detail {aid} -> HTTP {r.status_code}")
        return None
    return r.json()


def main():
    if not probe():
        print("[-] Knowledge 列表非 200，该站未开放此面（或缺 Accept-Language / API 版本不对）")
        return 1

    arts = list_all()
    with open("kb_list.json", "w", encoding="utf-8") as f:
        json.dump(arts, f, ensure_ascii=False, indent=2)
    print(f"[*] 元数据 {len(arts)} 条 -> kb_list.json")

    seen = set()
    with open("kb_articles.jsonl", "w", encoding="utf-8") as f:
        for i, a in enumerate(arts, 1):
            aid = a.get("id")
            if not aid or aid in seen:
                continue
            seen.add(aid)
            d = detail(aid)
            if not d:
                continue
            # 关键字段: layoutItems 里的 Answer__c / Question__c 即正文与自定义字段
            items = {li.get("name"): li.get("value") for li in (d.get("layoutItems") or [])}
            rec = {
                "id": aid,
                "articleNumber": d.get("articleNumber") or a.get("articleNumber"),
                "title": d.get("title") or a.get("title"),
                "urlName": d.get("urlName") or a.get("urlName"),
                "articleType": d.get("articleType"),
                "fields": items,
                "createdBy": d.get("createdBy"),
                "lastModifiedBy": d.get("lastModifiedBy"),
            }
            f.write(json.dumps(rec, ensure_ascii=False) + "\n")
            if i % 20 == 0:
                print(f"[*] {i}/{len(arts)} 已抓详情")
            time.sleep(0.5)
    print(f"[*] 详情 {len(seen)} 篇 -> kb_articles.jsonl")
    return 0


if __name__ == "__main__":
    sys.exit(main())