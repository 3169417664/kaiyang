#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
XT.com 交易信号 public/getById 自增 ID 枚举（只读）
用法:
  python3 xt_trade_signal_getbyid_enum.py --start 1 --end 130750 --out signals.jsonl --rate 2

判据:
  - HTTP 200 + {"returnCode":0,"result":{...}} => 有效记录
  - {"result":null} => 该 ID 无记录
  - 401 / "Token expire." => 打到了私有端点，不是本接口
说明:
  - 不需要账号、Cookie、Token、签名；只需要普通浏览器 UA + device: web。
  - 脚本用空 ProxyHandler 强制直连，避免系统/环境代理污染结果。
  - 请遵守授权边界：只做字段统计/抽检，不要批量落盘他人完整明细。
"""
import argparse
import json
import time
import urllib.request

BASE = "https://www.xt.com"
PATH = "/fapi/strategy/v1/trade-signal/public/getById"
UA = ("Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 "
      "(KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36")

# 强制不走环境代理，避免代理页造成假响应
OPENER = urllib.request.build_opener(urllib.request.ProxyHandler({}))


def fetch(signal_id: int, timeout: int = 15):
    url = f"{BASE}{PATH}?id={signal_id}"
    req = urllib.request.Request(url, headers={
        "User-Agent": UA,
        "Accept": "application/json",
        "device": "web",
    })
    with OPENER.open(req, timeout=timeout) as r:
        return r.status, r.read().decode("utf-8", "replace")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--start", type=int, default=1)
    ap.add_argument("--end", type=int, default=130750)
    ap.add_argument("--out", default="signals.jsonl")
    ap.add_argument("--rate", type=float, default=2.0, help="每秒请求数，建议 <=2")
    args = ap.parse_args()

    sleep = 1.0 / args.rate if args.rate > 0 else 0.5
    valid = null = err = 0
    with open(args.out, "w", encoding="utf-8") as f:
        for sid in range(args.start, args.end + 1):
            try:
                status, body = fetch(sid)
                j = json.loads(body)
                res = j.get("result")
                if isinstance(res, dict):
                    valid += 1
                    rec = {
                        "id": res.get("id"),
                        "accountId": res.get("accountId"),
                        "userId": res.get("userId"),
                        "symbol": res.get("symbol"),
                        "positionSide": res.get("openPositionSide"),
                        "openPrice": res.get("openPrice"),
                        "takeProfitPrice": res.get("takeProfitPrice"),
                        "stopLossPrice": res.get("stopLossPrice"),
                        "leverage": res.get("leverage"),
                        "usageScope": res.get("usageScope"),   # 1=All, 2=直接好友, 3=直接+间接好友
                        "deleteFlag": res.get("deleteFlag"),
                        "createdTime": res.get("createdTime"),
                    }
                    f.write(json.dumps(rec, ensure_ascii=False) + "\n")
                else:
                    null += 1
            except Exception as e:
                err += 1
                print(f"[!] id={sid} {type(e).__name__}: {e}", flush=True)
            finally:
                time.sleep(sleep)
            if (sid - args.start + 1) % 200 == 0:
                print(f"[*] id={sid} valid={valid} null={null} err={err}", flush=True)

    print(f"[+] done valid={valid} null={null} err={err} -> {args.out}")


if __name__ == "__main__":
    main()