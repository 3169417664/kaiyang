#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
S3 / CloudFront 自定义域：已知对象 key 的匿名 GetObject 判定（ListBucket 403 场景专用）

背景：桶策略可以只给 s3:GetObject 而不给 s3:ListBucket。
     此时 /?list-type=2 回 403 AccessDenied，但任何真实对象 key 仍可匿名下载。
     本脚本不枚举桶（那种情况请用 KB 851 的 listbucket 脚本），只做：
       1) 形态判定：ListBucket 是否 403（403 != 对象不可读）
       2) 对象判定：对给定真实 key 做 HEAD + Range，记录 status/ctype/size/服务端头
       3) 真假分叉：随机 key 必须 403，排除 CDN 统一伪造 200
       4) 汇总判定：哪些 key 真正匿名可读

用法:
  python s3_open_object_known_key_probe.py \
      --host recordings.example.com --host assets.example.com \
      --keys keys.txt                 # 每行一个 key（相对路径，不带前导 /）
  python s3_open_object_known_key_probe.py --host h --key "2023/10/17/a b.mp4"

判据（每条 200 都必须同时满足才算成立）:
  HTTP 200
  Server: AmazonS3                      （或响应头含 x-amz-* 系列）
  Content-Type 与扩展名族一致（video/mp4、application/pdf、application/zip ...）
  Content-Length > 0 且与业务内容量级相符
  Content-Type 不是 text/html（那是 CF/SPA 回落）

依赖: requests
注意: Windows 上若开 TUN/fake-IP，必须 trust_env=False（本脚本已默认），
      否则会拿到代理拦截页，造成「全 403」的假阴性。
"""
import argparse
import os
import random
import re
import string
import sys
import urllib.parse

import requests

UA = ("Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 "
      "(KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36")

GOOD_CT = ("video/", "audio/", "image/", "application/pdf", "application/zip",
           "application/octet-stream", "text/plain")


def new_session():
    s = requests.Session()
    s.trust_env = False          # 关键：绕开 TUN / fake-IP / 系统代理
    s.headers.update({"User-Agent": UA, "Accept": "*/*"})
    return s


def rnd_tag(n=6):
    return "".join(random.choice(string.ascii_lowercase + string.digits) for _ in range(n))


def check_shape(s, host):
    """ListBucket 形态：200 可列举 / 403 不可列举 / 其它异常。"""
    url = "https://%s/?list-type=2&max-keys=5" % host
    try:
        r = s.get(url, timeout=30, allow_redirects=False, verify=False)
    except Exception as e:
        return {"verdict": "EXC", "detail": str(e)}
    body = (r.text or "")[:400]
    is_s3_xml = "<ListBucketResult" in (r.text or "")
    is_access_denied = "<Code>AccessDenied</Code>" in (r.text or "")
    return {
        "verdict": ("LISTABLE" if (r.status_code == 200 and is_s3_xml)
                    else "NOT_LISTABLE" if (r.status_code == 403 and is_access_denied)
                    else "ODD_%d" % r.status_code),
        "http": r.status_code,
        "server": r.headers.get("Server", ""),
        "via": r.headers.get("Via", ""),
        "region": r.headers.get("x-amz-bucket-region", ""),
        "x_cache": r.headers.get("X-Cache", ""),
        "detail": body[:160].replace("\n", " "),
    }


def probe_key(s, host, key, force_origin=False):
    """HEAD + Range 只取前 1KB；返回结构化结果。"""
    enc = urllib.parse.quote(key, safe="/")
    url = "https://%s/%s" % (host, enc)
    if force_origin:
        url += ("&" if "?" in url else "?") + "v=" + rnd_tag()
    try:
        r = s.head(url, headers={"Range": "bytes=0-1023"}, timeout=30,
                   allow_redirects=False, verify=False)
    except Exception as e:
        return {"key": key, "http": "EXC", "err": str(e)}
    ctype = r.headers.get("Content-Type", "")
    size = r.headers.get("Content-Length", "")
    info = {
        "key": key,
        "http": r.status_code,
        "ctype": ctype,
        "size": size,
        "server": r.headers.get("Server", ""),
        "via": r.headers.get("Via", ""),
        "x_cache": r.headers.get("X-Cache", ""),
        "sse": r.headers.get("x-amz-server-side-encryption", ""),
        "storage": r.headers.get("x-amz-storage-class", ""),
        "etag": r.headers.get("ETag", ""),
        "meta": {k: v for k, v in r.headers.items() if k.lower().startswith("x-amz-meta-")},
    }
    info["public_read"] = bool(
        r.status_code == 200
        and "amazons3" in info["server"].lower()
        and ctype.lower().startswith(GOOD_CT)
        and not ctype.lower().startswith("text/html")
    )
    if r.status_code == 200 and ctype.lower().startswith("text/html"):
        info["note"] = "200 但 text/html：CF/SPA 回落，假阳性"
    return info


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--host", action="append", required=True,
                    help="目标子域，可重复（如 recordings.example.com）")
    ap.add_argument("--keys", help="key 列表文件，每行一个相对 key")
    ap.add_argument("--key", action="append", default=[], help="单个 key，可重复")
    ap.add_argument("--origin-query", action="store_true",
                    help="追加随机 query 强制 CF 回源（X-Cache: Hit 时用）")
    args = ap.parse_args()

    keys = list(args.key)
    if args.keys:
        with open(args.keys, encoding="utf-8") as f:
            keys += [ln.strip() for ln in f if ln.strip() and not ln.startswith("#")]
    if not keys:
        print("[!] 至少给一个真实 key（--key 或 --keys）。没有真实 key 时本场景不可判定。")
        return 2

    s = new_session()
    for host in args.host:
        print("=" * 78)
        print("HOST %s" % host)
        shape = check_shape(s, host)
        print("  [shape] %s http=%s region=%s server=%s via=%s x-cache=%s"
              % (shape.get("verdict"), shape.get("http"), shape.get("region"),
                 shape.get("server"), shape.get("via"), shape.get("x_cache")))
        if shape.get("verdict") == "LISTABLE":
            print("  [!] 该主机可匿名 ListBucket，改用 KB 851 的全量枚举脚本更划算。")
        elif shape.get("verdict") == "NOT_LISTABLE":
            print("  [i] 不可列举（只缺 s3:ListBucket），继续用已知 key 测对象级读权限。")

        # 真假分叉：随机 key 必须 403
        neg_key = "zz-none-%s.mp4" % rnd_tag()
        neg = probe_key(s, host, neg_key, force_origin=False)
        print("  [neg] random key %s -> http=%s ctype=%s"
              % (neg_key, neg.get("http"), neg.get("ctype", "")))

        hits = 0
        for k in keys:
            r = probe_key(s, host, k, force_origin=args.origin_query)
            if r.get("http") == 200 and r.get("public_read"):
                hits += 1
                flag = "PUBLIC-READ"
            elif r.get("http") == 200:
                flag = "200-BUT-SUSPECT"
            else:
                flag = "DENIED/ERR"
            print("  [%s] http=%s size=%s ctype=%s sse=%s x-cache=%s key=%s"
                  % (flag, r.get("http"), r.get("size") or "-", r.get("ctype") or "-",
                     r.get("sse") or "-", r.get("x_cache") or "-", k[:96]))
            if r.get("note"):
                print("        note: %s" % r["note"])
            if r.get("meta"):
                print("        meta: %s" % r["meta"])

        print("  [summary] %d/%d keys anonymous-readable; random-key control http=%s"
              % (hits, len(keys), neg.get("http")))
        if hits and neg.get("http") == 403:
            print("  [verdict] OBJECT-LEVEL ANON READ CONFIRMED（已知 key 200 / 随机 key 403，分叉成立）")
        elif hits and neg.get("http") == 200:
            print("  [verdict] 随机 key 也 200 → 疑似统一回落或全桶公开，需 GET 正文复核后再定性")
        elif not hits:
            print("  [verdict] 本轮 key 全 403：对象未公开 / key 已失效 / 已修复，换 key 或换主机重试")
    return 0


if __name__ == "__main__":
    sys.exit(main())

# ---------------------------------------------------------------------------
# 实测记录（2026-11-07 task#32 / finding 1386，Windows curl + python3.13）
#
# 目标 A：recordings.getsetup.io —— CloudFront(OAI) -> gsu-recordings (us-east-1)
#   /?list-type=2&max-keys=1000   -> 403 AccessDenied 111B
#                                    Via: ...cloudfront.net, x-amz-bucket-region: us-east-1
#   5 条真实 key HEAD + Range     -> 5/5 200, video/mp4
#                                    149,302,970 / 459,649,935 / 580,489,935 /
#                                    358,122,837 / 373,955,531 bytes
#                                    Server: AmazonS3, x-amz-server-side-encryption: AES256
#   随机 key zz-none-52534.mp4    -> 403 AccessDenied
#   config/env/index/manifest/.env/sitemap/.vtt/.srt/.json/.jpg -> 全 403
#   gsu-recordings.s3.us-east-1.amazonaws.com/<同一 key> -> 403（仅放行 CF OAI）
#
# 目标 B：assets.getsetup.io —— 同族桶
#   /?list-type=2                  -> 403 AccessDenied
#   36 条真实 key                  -> 27/36 200（162MB ~ 2,118,xxxxxx B）
#                                    含 ent-throat-consultation-*、general-counselling-by-dr-* 等
#                                    健康/心理咨询类录像
#
# key 来源：目标自有 Strapi content-api 响应中的 videoUrl 字段（本轮 92 条真实 mp4 key）
# 命名规律（recordings）：
#   YYYY/MM/DD/<ISO8601 冒号换点>--session.class.<sessionId>.<epoch>.<rand>--<slug>--shared-screen-with-speaker-view.mp4
#
# PII 边界：149MB 样本前 3,144,576B ASCII 正则 email=0 / phone=0；无 x-amz-meta-*；sidecar 全 403。
#          只能定性为「隐私敏感媒体未授权下载」，不要写成邮箱/手机号泄露。
# ---------------------------------------------------------------------------