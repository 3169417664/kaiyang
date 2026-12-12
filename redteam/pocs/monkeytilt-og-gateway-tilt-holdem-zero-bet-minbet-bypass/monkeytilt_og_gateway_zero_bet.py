#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
monkeytilt og-gateway tilt-holdem-008 零额下注绕过 min_bet 复现脚本

结论（2026-11-07 实测）：
  零注可开出真实牌局（min_bet=0.01 未被执行），但派彩按注额比例计算，
  零注赢局派彩为 0，任何正注额被余额校验拦截 → 无资金产出。

用法：
  export MT_COOKIE='sessionid=<REDACTED>; csrftoken=<REDACTED>'
  export MT_CSRF='<REDACTED>'
  python3 monkeytilt_og_gateway_zero_bet.py

依赖：pip install requests websockets
"""

import asyncio
import json
import os
import uuid

import requests
import websockets

BASE = "https://monkeytilt.com"
GW = "wss://og-gateway.mt-prod.ue2.monkeytilt.pro"
GAME_ID = "tilt-holdem-008"

COOKIE = os.environ["MT_COOKIE"]          # sessionid=...; csrftoken=...
CSRF = os.environ["MT_CSRF"]

HEADERS = {
    "Cookie": COOKIE,
    "X-CSRFToken": CSRF,
    "Origin": BASE,
    "Referer": BASE + "/",
    "Content-Type": "application/json",
    "User-Agent": "Mozilla/5.0",
}


def launch():
    """1) 用已登录会话换取 casinoSessionId（余额可以为 0）"""
    r = requests.post(
        f"{BASE}/api/v1/games/{GAME_ID}/launch/",
        headers=HEADERS,
        json={"mode": "real"},
        timeout=20,
    )
    r.raise_for_status()
    data = r.json()
    print("[launch]", r.status_code, data)
    return data["session_id"]


def game_config(sid):
    """2) 读游戏配置：证明服务端自己声明 min_bet=0.01（应被执行）"""
    r = requests.get(
        f"{GW.replace('wss://', 'https://')}/v1/games/configs",
        params={"game_id": GAME_ID, "game_session_id": sid},
        timeout=20,
    )
    print("[config]", r.status_code, r.text[:800])
    return r.json()


def balance(sid):
    """4) 开局前后看余额，区分「零本金进场」与「余额注入」"""
    r = requests.get(
        f"{GW.replace('wss://', 'https://')}/v1/players/balance",
        params={"game_session_id": sid, "game_id": GAME_ID},
        timeout=20,
    )
    print("[balance]", r.status_code, r.text[:300])
    return r.json()


async def play_zero_bet(sid):
    """3) WS 鉴权 + 零额 Bet"""
    url = f"{GW}/v1/ws?game_session={sid}&game_id={GAME_ID}"
    async with websockets.connect(url, additional_headers={"Origin": BASE}) as ws:
        # 鉴权：type 必须是 Authenticate；写成 GameEvent 会回 CLIENT_NOT_AUTHENTICATED
        await ws.send(json.dumps({
            "type": "Authenticate",
            "action": "auth",
            "game_id": GAME_ID,
            "data": {},
            "action_id": str(uuid.uuid4()),
        }))
        print("[auth]", await ws.recv())

        # Bet：eventOrder 从 1 起（鉴权不计序），否则 EVENT_ORDER_OUT_OF_SYNC
        await ws.send(json.dumps({
            "type": "GameEvent",
            "action": "Bet",
            "game_id": GAME_ID,
            "data": {"ante": 0, "blind": 0, "progressive": 0, "currency": "USD"},
            "eventOrder": 1,
            "action_id": str(uuid.uuid4()),
        }))

        # 判据：GameUpdate 带 round_id + player_hole + next_actions = min_bet 未执行
        for _ in range(5):
            msg = await ws.recv()
            print("[ws]", msg[:1200])
            try:
                obj = json.loads(msg)
            except Exception:
                continue
            if obj.get("type") == "GameUpdate" and "round_id" in obj:
                print("[HIT] round_id =", obj["round_id"])
                return obj


async def main():
    sid = launch()
    game_config(sid)
    balance(sid)
    await play_zero_bet(sid)
    balance(sid)  # 前后一致 = 零本金进场，不是余额注入


if __name__ == "__main__":
    asyncio.run(main())


# ---------------------------------------------------------------------------
# 对照实验（全为实测，别再重走）
# ---------------------------------------------------------------------------
# 负额：
#   {"ante":-1,"blind":0,"progressive":0}
#   -> {"type":"Error","code":"INVALID_INPUT_SCHEMA",
#       "message":"validation failed: jsonschema: '/data/ante' ... minimum: must be >= 0 but found -1"}
#   {"ante":0.01,"blind":-1,...} -> blind 同理被 minimum 拒绝
#   结论：符号翻转 / 余额下溢 不成立
#
# 最小正额（余额 0 时）：
#   {"ante":0.01,"blind":0}   -> INSUFFICIENT_FUNDS
#   {"ante":0,"blind":0.01}   -> INSUFFICIENT_FUNDS
#   结论：服务端对 ante+blind 总额做余额校验，只有总额恰为 0 才放行
#
# 客户端指定 play：
#   {"ante":0,"blind":0,"play":0.01}
#   -> INVALID_INPUT_SCHEMA: additionalProperties 'play' not allowed
#
# 零注打完整局：
#   Bet -> Raise4x -> Raise2x -> Raise1x -> Raise1x
#   -> outcome=player_wins, total_payout="0",
#      payouts={"ante":"0","blind":"0","play":"0"}, 前后 balance 均 0
#   结论：无免费奖金，派彩严格按注额比例
#
# progressive 固定派彩（四条 200 / 皇家同花顺 5000）：
#   需实付 5.0 progressive 注额（余额 0 会被拒），且需命中极低概率牌型
#   -> 未取得可复现路径
# ---------------------------------------------------------------------------
