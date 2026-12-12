#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
branch_shortlink_invitecode_harvest.py

通用原语：Branch.io 短链（<brand>.app.link/<key>）公开预览页把 Branch 参数
以 base64url(JSON) 内联在 link_click_id=link-<数字id>-<b64> 中。
若业务把敏感参数塞进 Branch 链接（如 invite_code / 手机号 / 内推码 / 优惠券），
任何人无需凭据 GET 短链即可解出。

本脚本做三件事：
  1) 取公开短链清单（Wayback CDX；也可 --urls-file 自带清单）
  2) 逐条无凭证 GET，抽 link_click_id 载荷并解码
  3) 输出 {short_key -> 关键字段}，用于后续业务接口复用（如 medfriend connect）

用法：
  # 自校验（不联网，验证解码器）
  python branch_shortlink_invitecode_harvest.py selftest

  # 从 Wayback 拿短链并解码（示例：某品牌 app.link）
  python branch_shortlink_invitecode_harvest.py harvest \
      --domain example.app.link --limit 300 --delay 1.0 --out codes.json

  # 已有清单（每行一个 key 或完整 URL）
  python branch_shortlink_invitecode_harvest.py harvest \
      --urls-file keys.txt --delay 1.0 --out codes.json

  # 只解一条做定标
  python branch_shortlink_invitecode_harvest.py one --url https://example.app.link/abc123XYZ

要点：
  * 必须用「非浏览器 UA」命中 AMP 变体（curl/8.x、python-requests 均可），
    Chrome UA 会拿到 desktop deepview 页：通常没有 code，但仍会显示 og_title 里的姓名。
  * 不要跟随跳转（allow_redirects=False）：预览页就是 200 HTML 本体。
  * 本机有 TUN / fake-IP / 全局代理时 requests 要 trust_env=False，curl 加 --noproxy '*'。
"""
import argparse
import base64
import json
import re
import sys
import time

import requests

S = requests.Session()
S.trust_env = False  # TUN / fake-IP / 全局代理环境必需

# 预览页里 link_click_id 形如：link-1647399689152502249-eyIkJG9nX3RpdGxlIjoi...
# 数字段是 Branch link id，后段是 base64url(JSON)。base64url 不含 &，可安全截到引号/空白。
RE_CLICK = re.compile(r"link-(\d{6,})-([A-Za-z0-9_\-]+={0,2})")
# 兜底：任意 base64 块里解出含 invite_code / og_title 的 JSON
RE_B64 = re.compile(r"[A-Za-z0-9_\-]{40,}={0,2}")

KEYS_OF_INTEREST = (
    "invite_code", "inviteCode", "code", "referral_code", "promo_code",
    "coupon", "$og_title", "$og_description", "~channel", "~campaign",
    "~feature", "~id", "~tags",
)


def b64url_decode(s):
    s = s.strip().replace("\r", "").replace("\n", "")
    if len(s) % 4 == 1:          # 非法长度，直接判废，别抛
        raise ValueError("bad b64 length")
    pad = "=" * (-len(s) % 4)
    return base64.urlsafe_b64decode(s + pad)


def try_json(b):
    try:
        return json.loads(b.decode("utf-8", "replace"))
    except Exception:
        return None


def parse_payloads(html):
    """从一个预览页 HTML 里抽出所有可解的 Branch JSON 载荷。"""
    out = []
    seen = set()
    for m in RE_CLICK.finditer(html):
        link_id, blob = m.group(1), m.group(2)
        try:
            d = try_json(b64url_decode(blob))
        except Exception:
            continue
        if isinstance(d, dict) and id(d) not in seen:
            d.setdefault("~link_id", link_id)
            out.append(d)
            seen.add(id(d))
    # 兜底：扫描其它 base64 块（不同变体/嵌套字段）；解码失败一律跳过
    for m in RE_B64.finditer(html):
        try:
            d = try_json(b64url_decode(m.group(0)))
        except Exception:
            continue
        if isinstance(d, dict) and ("invite_code" in d or "$og_title" in d):
            out.append(d)
    # 同一载荷常在多个 meta/属性里重复内联，按业务字段去重
    uniq, kseen = [], set()
    for d in out:
        key = repr(sorted((k, str(v)) for k, v in d.items()
                          if k in KEYS_OF_INTEREST or k == "~link_id"))
        if key not in kseen:
            kseen.add(key)
            uniq.append(d)
    return uniq


def pick(d):
    """从载荷里挑出复用者真正要的字段。"""
    r = {}
    for k in KEYS_OF_INTEREST:
        if k in d and d[k] not in ("", None):
            r[k] = d[k]
    # 常见嵌套：$og_title = "Connect with <姓名>" 里含姓名
    t = d.get("$og_title") or ""
    m = re.search(r"(?:connect with|invite|join)\s+(.+)$", t, re.I)
    if m:
        r["inviter_name"] = m.group(1).strip()
    return r


def fetch(url, ua="curl/8.4.0", timeout=25):
    h = {"User-Agent": ua, "Accept": "*/*", "Accept-Language": "en-US,en;q=0.9"}
    return S.get(url, headers=h, timeout=timeout, allow_redirects=False)


def harvest_one(url):
    try:
        r = fetch(url)
    except Exception as e:
        return {"url": url, "error": "%s: %s" % (type(e).__name__, e)}
    res = {"url": url, "status": r.status_code, "len": len(r.content),
           "ctype": r.headers.get("Content-Type", ""),
           "server": r.headers.get("Server", ""),
           "x_cache": r.headers.get("X-Cache", "")}
    if r.status_code != 200:
        res["error"] = "non-200"
        return res
    payloads = parse_payloads(r.text)
    if not payloads:
        res["error"] = "no branch payload (UA/变体不符或非 Branch 短链)"
        return res
    res["payloads"] = payloads
    res["picked"] = pick(payloads[0])
    return res


def cdx_urls(domain, limit=3000):
    u = ("http://web.archive.org/cdx/search/cdx?url=%s&matchType=domain"
         "&output=json&collapse=urlkey&filter=statuscode:200&limit=%d"
         % (domain, limit))
    r = requests.get(u, timeout=90, headers={"User-Agent": "curl/8.4.0"})
    rows = r.json()
    urls = []
    for row in rows[1:]:  # 首行是表头
        if len(row) >= 3:
            urls.append(row[2])
    return urls, len(r.content)


def cmd_one(a):
    print(json.dumps(harvest_one(a.url), ensure_ascii=False, indent=2))


def cmd_harvest(a):
    if a.urls_file:
        keys = [l.strip() for l in open(a.urls_file, encoding="utf-8") if l.strip()]
        urls = [(k if k.startswith("http") else "https://%s/%s" % (a.domain, k))
                for k in keys] if a.domain else keys
    else:
        urls, cdx_len = cdx_urls(a.domain, a.limit)
        print("[cdx] %s -> %d unique urls (body %dB)" % (a.domain, len(urls), cdx_len))
        urls = urls[:a.limit]

    results, hits = [], []
    t0 = time.time()
    for i, u in enumerate(urls, 1):
        r = harvest_one(u)
        results.append(r)
        p = r.get("picked") or {}
        if p.get("invite_code") or p.get("inviter_name"):
            hits.append(r)
            print("[+] %s -> %s" % (u, json.dumps(p, ensure_ascii=False)))
        if i % 25 == 0:
            print("... %d/%d %.1fs" % (i, len(urls), time.time() - t0))
        if a.delay:
            time.sleep(a.delay)

    if a.out:
        json.dump(results, open(a.out, "w", encoding="utf-8"),
                  ensure_ascii=False, indent=1)
    print("[done] %d fetched, %d with code/name, %.1fs, out=%s"
          % (len(results), len(hits), time.time() - t0, a.out))


def cmd_selftest(a):
    sample = {"$og_title": "Connect with John Doe", "$publicly_indexable": "false",
              "~feature": "medfriend", "~campaign": "medfriend", "~channel": "sms",
              "invite_code": "9HH6", "~id": "1647399689152502249"}
    blob = base64.urlsafe_b64encode(json.dumps(sample, separators=(",", ":")).encode()).decode().rstrip("=")
    html = ('<meta property="al:android:url" content="medisafe://open?_branch_referrer=H4sIAAAA'
            '&link_click_id=link-1647399689152502249-%s&x=1" />' % blob)
    got = parse_payloads(html)
    assert got, "no payload parsed"
    picked = pick(got[0])
    assert picked.get("invite_code") == "9HH6", picked
    assert picked.get("inviter_name") == "John Doe", picked
    print("[selftest] OK:", json.dumps(picked, ensure_ascii=False))
    print("[selftest] full payload keys:", sorted(got[0].keys()))


def main():
    ap = argparse.ArgumentParser()
    sub = ap.add_subparsers(dest="cmd", required=True)
    sub.add_parser("selftest")
    p = sub.add_parser("one"); p.add_argument("--url", required=True)
    p = sub.add_parser("harvest")
    p.add_argument("--domain", default="", help="如 example.app.link")
    p.add_argument("--urls-file", default="")
    p.add_argument("--limit", type=int, default=300)
    p.add_argument("--delay", type=float, default=1.0)
    p.add_argument("--out", default="codes.json")
    a = ap.parse_args()
    {"selftest": cmd_selftest, "one": cmd_one, "harvest": cmd_harvest}[a.cmd](a)


if __name__ == "__main__":
    main()

# ============================================================================
# 附录 A · 实测原始请求/响应（2026-11-07，自控账号生成的短链）
# ============================================================================
# 请求（匿名单请求，不跟随跳转）：
#   GET /t5wSrwRgR7b HTTP/1.1
#   Host: medisafe.app.link
#   User-Agent: curl/8.4.0
#   Accept: */*
#
# 响应：
#   HTTP/1.1 200 OK
#   Content-Type: text/html; charset=utf-8
#   Content-Length: 14361
#   Server: openresty
#   X-Cache: Miss from cloudfront
#
#   ... <meta property="al:android:url"
#        content="medisafe://open?_branch_referrer=H4sI...&link_click_id=link-1647399689152502249-eyIk..."> ...
#
# 解码 link-1647399689152502249- 之后的 base64url：
#   {
#     "$og_title": "Connect with <inviter fname>",
#     "$publicly_indexable": "false",
#     "~feature": "medfriend",
#     "~campaign": "medfriend",
#     "~channel": "sms",
#     "$desktop_deepview": "mf_landing_page",
#     "+url": "https://<brand>.app.link/<key>",
#     "~link_type": "SHORT_LINK",
#     "~id": "1647399689152502249",
#     "invite_code": "<CODE>",        <-- 业务口令，明文
#     "$og_description": "<inviter> wants you to be notified if they forget their meds...",
#     "source": "Android"
#   }
#
# 下游（机理见 KB 853 / 819）：
#   POST /api/v3/user/<B_ID>/medfriend/invite/<CODE>/connect  {}
#   Authorization: Bearer <B_TOKEN> / Installation-Id: <B_UUID>
#   → 200 {"user_type":"medfriend","userId":<B_ID>,"user":{
#           "id":<A_ID>,"account":"<REDACTED_EMAIL>","fname":"<A_FNAME>",
#           "phone":"+1XXXXXXXXXX","birthYear":1990,"authToken":"<REDACTED>"}}
#
# ============================================================================
# 附录 B · 变体对照（同一短链）
# ============================================================================
#   curl/8.4.0     → 200, 14361B, AMP 预览页, 含 link_click_id 载荷 => 有 invite_code
#   Chrome/130     → 200,  ~4700B, desktop deepview, 无码, 但 $og_title 显示 "Connect with <全名>"
#   okhttp/4.12.0  → 200,  ~5300B, app 跳转页, 无码
#
# ============================================================================
# 附录 C · 批量来源与时效性（决定能不能变成 PII）
# ============================================================================
# * Wayback CDX: 2924 条唯一短链，前 300 条解出 297 个真实码 + 真实姓名，归档 2025-10~2025-11。
#   但这些码在下游 connect 均为 400 "code already used" / "expired code"（6 码 0/6），
#   因为归档是历史快照。=> 该来源只证明"泄露面"，要产出 UserDto 需要当前在传播的新鲜短链。
# * Common Crawl / urlscan 对本目标试探未取到可用 JSON（已证否路线，别重复投入）。
# * connect 每账号约 5 次失败预算（含 expired/used），第 5~6 次 400 "Locked User"，约 7 分钟自恢复。
#   先做 DELETE 三态 oracle（400 不存在 / 403 他人 / 200 本人，无副作用）预筛，再 connect。