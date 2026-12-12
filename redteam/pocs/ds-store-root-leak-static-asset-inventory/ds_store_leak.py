#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
.DS_Store 泄露探测 + 解析（零依赖，python3 标准库即可）

原理：macOS Finder 在浏览过的每个目录里写一个 .DS_Store（Bud1 格式），
      内部以 UTF-16 存该目录下的文件名。静态站若在 Mac 上 build 后整目录
      上传（常见于 Next.js `output: 'export'` + rsync/scp），隐藏文件不会被清掉，
      于是每个目录的 .DS_Store 都能被公网直接下载 —— 等于把目录清单白送。

用法：
    python ds_store_leak.py https://example.com
    python ds_store_leak.py https://example.com --recurse
    python ds_store_leak.py https://example.com --proxy http://127.0.0.1:7892
"""
import argparse
import re
import urllib.error
import urllib.parse
import urllib.request

UA = ("Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 "
      "(KHTML, like Gecko) Chrome/124.0 Safari/537.36")
MAGIC = b"\x00\x00\x00\x01Bud1"


def http_get(url, proxy=None, timeout=20):
    req = urllib.request.Request(url, headers={
        "User-Agent": UA,
        "Accept": "*/*",
        "Accept-Encoding": "identity",
    })
    handlers = []
    if proxy:
        handlers.append(urllib.request.ProxyHandler({"http": proxy, "https": proxy}))
    opener = urllib.request.build_opener(*handlers)
    try:
        with opener.open(req, timeout=timeout) as r:
            return r.status, dict(r.headers), r.read()
    except urllib.error.HTTPError as e:
        return e.code, dict(e.headers), e.read() or b""
    except Exception as e:  # noqa: BLE001
        return -1, {}, str(e).encode()


def extract_names(blob, minlen=3):
    """DS_Store 里的文件名以 UTF-16 存放；LE/BE 都试，再补一遍单字节 ASCII。"""
    names = []
    for pat, enc in ((rb"(?:[\x20-\x7e]\x00){%d,}" % minlen, "utf-16-le"),
                     (rb"(?:\x00[\x20-\x7e]){%d,}" % minlen, "utf-16-be")):
        names += [m.decode(enc, "ignore") for m in re.findall(pat, blob)]
    names += [m.decode("ascii", "ignore")
              for m in re.findall(rb"[\x20-\x7e]{%d,}" % minlen, blob)]

    out, seen = [], set()
    for s in names:
        s = s.strip("\x00 ")
        if not s or s in seen:
            continue
        if re.fullmatch(r"[\w.\-()\[\] ]{2,80}", s):   # 去噪：只留像文件名/目录名的串
            seen.add(s)
            out.append(s)
    return out


def probe(base, proxy=None):
    url = base.rstrip("/") + "/.DS_Store"
    code, hdr, body = http_get(url, proxy)
    ok = code == 200 and body.startswith(MAGIC)
    print(f"[{'HIT ' if ok else 'MISS'}] {url}  -> {code} / {len(body)}B"
          f" / {hdr.get('Content-Type', '-')} / Etag={hdr.get('Etag', '-')}")
    if not ok:
        if code == 200:
            print("    200 但不是 Bud1 魔数：多半是 SPA 通配兜底 / 自定义 404 返首页，判为假阳性")
        elif code in (403, 404, 410):
            print("    nginx/Cloudflare 已 deny hidden file，或该目录确无此文件")
        return None
    names = extract_names(body)
    print(f"    解析出 {len(names)} 个字符串：")
    for n in names:
        print("      ", n)
    return names


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("base", help="如 https://example.com")
    ap.add_argument("--recurse", action="store_true",
                    help="把解析出的目录名当子目录继续探 .DS_Store")
    ap.add_argument("--proxy", default=None, help="如 http://127.0.0.1:7892")
    args = ap.parse_args()

    names = probe(args.base, args.proxy)
    if not names or not args.recurse:
        return

    dirs = [n for n in names if "." not in n and len(n) < 40]
    for d in dict.fromkeys(dirs):
        probe(args.base.rstrip("/") + "/" + urllib.parse.quote(d), args.proxy)


if __name__ == "__main__":
    main()