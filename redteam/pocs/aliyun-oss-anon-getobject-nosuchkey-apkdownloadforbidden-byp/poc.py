#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""阿里云 OSS 匿名读面三态判定 + IPA/APK 分发桶 (ApkDownloadForbidden) 绕过探测。

用法:
    python aliyun_oss_anon_read_probe.py BUCKET1.oss-cn-shanghai.aliyuncs.com BUCKET2.oss-cn-beijing.aliyuncs.com
    python aliyun_oss_anon_read_probe.py --keys keys.txt BUCKET2.oss-cn-beijing.aliyuncs.com

前置: 公网 HTTPS 可达 OSS 原生端点, 零凭据。脚本强制 trust_env=False/verify=False,
      避免本机 TUN / fake-IP / 全局代理返回拦截页造成误判。
只读: 只发 GET, 不 PUT/DELETE。列举成功时只报对象数与样例 key, 不批量下载。

判据:
    随机不存在 key  → 404 <Code>NoSuchKey</Code>          => 匿名 GetObject 已放行
    随机不存在 key  → 403 <Code>AccessDenied</Code>        => 私有桶(必做阴性对照)
    随机不存在 key  → 404 <Code>NoSuchBucket</Code>        => 桶/region 错或 DNS 劫持
    /?list-type=2  → 200 <ListBucketResult>               => 匿名可列举(最高价值)
    /?list-type=2  → 403 AccessDenied                    => 可读不可列, 只能猜 key
    裸 .ipa/.apk   → 400 <Code>ApkDownloadForbidden</Code> => 桶级分发限制(随机 key 也 400)
    .ipa?x-oss-process=image/info → 404 NoSuchKey          => 绕过桶级检查, oracle 恢复
"""
import argparse
import json
import re
import sys
import uuid

import requests

TIMEOUT = 15
UA = ("Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 "
      "(KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36")

CODE_RE = re.compile(r"<Code>([^<]+)</Code>")
MSG_RE = re.compile(r"<Message>([^<]*)</Message>")
KEY_RE = re.compile(r"<Key>([^<]*)</Key>")

DEFAULT_KEYS = [
    ".env", ".env.prod", ".env.bak", "application.yml", "application.properties",
    "config.json", "config.js", "config.yaml", "backup.zip", "backup.tar.gz",
    "db.sql", "dump.sql", "data.sql", "hashlist.txt", "manifest.plist",
    "app-release.apk", "index.json", "robots.txt", "sitemap.xml",
]


def new_session():
    s = requests.Session()
    s.trust_env = False          # 关键: 绕开 TUN / fake-IP / 全局代理
    s.verify = False
    s.headers.update({"User-Agent": UA, "Accept": "*/*"})
    return s


def get(s, url):
    try:
        r = s.get(url, timeout=TIMEOUT, allow_redirects=False)
        body = r.text or ""
        c = CODE_RE.search(body)
        m = MSG_RE.search(body)
        return {
            "status": r.status_code,
            "len": len(r.content),
            "code": c.group(1) if c else "",
            "msg": (m.group(1) if m else "")[:180],
            "ctype": r.headers.get("Content-Type", ""),
            "etag": r.headers.get("ETag", ""),
            "head": body[:200].replace("\n", " ").replace("\r", " "),
            "keys": KEY_RE.findall(body)[:20],
        }
    except Exception as e:  # noqa: BLE001
        return {"status": None, "len": 0, "code": "",
                "msg": f"ERR {type(e).__name__}: {e}",
                "ctype": "", "etag": "", "head": "", "keys": []}


def url_for(host, path="", query=""):
    u = f"https://{host}/{path.lstrip('/')}"
    if query:
        u += ("&" if "?" in u else "?") + query
    return u


def classify_random(g):
    if g["code"] == "NoSuchKey":
        return "ANON_GETOBJECT_ALLOWED"
    if g["code"] == "AccessDenied" and "Anonymous user has no right" in g["msg"]:
        return "PRIVATE_BUCKET"
    if g["code"] == "NoSuchBucket":
        return "NO_SUCH_BUCKET"
    if g["status"] == 200:
        return "UNEXPECTED_200(可能是 CDN/反代/SPA 回落, 判定作废)"
    return f"OTHER({g['status']}/{g['code'] or '-'})"


def probe_bucket(s, host, keys, do_keys):
    rnd = uuid.uuid4().hex
    print(f"\n=== {host} ===")
    res = {"bucket_host": host, "probe_id": rnd}

    res["get_random_txt"] = g = get(s, url_for(host, f"zzz-{rnd}.txt"))
    v = classify_random(g)
    print(f"[0] GET /zzz-{rnd}.txt -> {g['status']} {g['len']}B code={g['code']!r} msg={g['msg']!r}")
    print(f"    verdict = {v}")

    if v == "PRIVATE_BUCKET":
        print("    -> 私有桶, 不泄露 key 存在性, 停止该桶探测(这是必备阴性对照)")
    elif v == "NO_SUCH_BUCKET":
        print("    -> 桶名/region 错, 或 DNS 被通配/劫持, 换参数重来")
    elif v == "ANON_GETOBJECT_ALLOWED":
        print("    -> 匿名 GetObject 已放行(桶 ACL public-read 或 policy 给 * 授 oss:GetObject)")

    res["list"] = g = get(s, url_for(host, "", "list-type=2&max-keys=5"))
    if g["status"] == 200 and "ListBucketResult" in g["head"] or g["keys"]:
        print(f"[1] LIST 200 -> 匿名可列举! 样例 keys={g['keys'][:5]}")
    elif g["code"] == "AccessDenied":
        print(f"[1] LIST 403 AccessDenied -> 可读不可列(无法穷举, 只能猜 key)")
    else:
        print(f"[1] LIST {g['status']} code={g['code']!r} msg={g['msg']!r}")

    for sub in ("acl", "policy", "website", "cors", "referer", "logging",
                "tagging", "lifecycle", "inventory", "qos", "stat", "bucketInfo"):
        g = get(s, url_for(host, "", sub))
        res[f"sub_{sub}"] = g
        if g["status"] == 200:
            print(f"[1+] /?{sub} -> 200 (!) 值得单独记为一条发现: {g['head'][:120]}")

    res["get_random_ipa"] = g = get(s, url_for(host, f"zzz-{rnd}.ipa"))
    apk_blocked = g["code"] == "ApkDownloadForbidden"
    print(f"[2] GET /zzz-{rnd}.ipa -> {g['status']} {g['len']}B code={g['code']!r} msg={g['msg']!r}")
    if apk_blocked:
        print("    -> 桶级 IPA/APK 分发限制(随机不存在 key 也 400, 不能据此判对象不存在)")

    res["get_random_ipa_bypass"] = g = get(s, url_for(host, f"zzz-{rnd}.ipa",
                                                     "x-oss-process=image/info"))
    print(f"[2] GET /zzz-{rnd}.ipa?x-oss-process=image/info -> "
          f"{g['status']} {g['len']}B code={g['code']!r}")
    if apk_blocked and g["code"] == "NoSuchKey":
        print("    -> 绕过成立: 走 image 处理分支, 恢复对象存在性 oracle")
    elif apk_blocked:
        print("    -> 绕过未生效, 换其他参数再试")

    if do_keys:
        print(f"[3] 猜键 {len(keys)} 个 ...")
        hits = []
        for k in keys:
            g = get(s, url_for(host, k))
            tag = f"{g['status']}/{g['code'] or '-'}"
            if g["status"] == 200:
                hits.append({"key": k, "len": g["len"], "etag": g["etag"], "ctype": g["ctype"]})
                print(f"    HIT {k} -> 200 {g['len']}B etag={g['etag']}")
            elif g["code"] not in ("NoSuchKey", "ApkDownloadForbidden"):
                print(f"    ??? {k} -> {tag} {g['msg'][:60]}")
        res["key_hits"] = hits
        print(f"[3] 命中 {len(hits)} 个")

    return res


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("hosts", nargs="+", help="BUCKET.oss-cn-REGION.aliyuncs.com")
    ap.add_argument("--keys", help="自定义 key 清单文件(每行一个)")
    ap.add_argument("--no-keys", action="store_true", help="不猜键, 只做三态判定")
    ap.add_argument("-o", "--out", default="oss_probe_result.json")
    a = ap.parse_args()

    keys = DEFAULT_KEYS
    if a.keys:
        with open(a.keys, "r", encoding="utf-8", errors="ignore") as f:
            keys = [ln.strip() for ln in f if ln.strip()]

    s = new_session()
    out = []
    for h in a.hosts:
        out.append(probe_bucket(s, h.strip(), keys, not a.no_keys))

    with open(a.out, "w", encoding="utf-8") as f:
        json.dump(out, f, ensure_ascii=False, indent=2)
    print(f"\n[+] 结果已写入 {a.out}")


if __name__ == "__main__":
    sys.exit(main())