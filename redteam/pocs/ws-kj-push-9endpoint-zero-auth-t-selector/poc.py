#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
六合彩站群开奖推送 WebSocket 零鉴权验证（只读通道）
  9 端点 = 3 主机 × 22120/22121/22122；同一集群同一数据集
  唯一选择器 ?t=1|3|4|5 （1 香港六合彩 / 3 澳门六合彩 / 4 / 5）

判据：101 Switching Protocols + 约 0.2s 收到 opcode=1 文本帧，含 n/date/t 字段。
注意：
  * 必须 wss（同端口 http 回 400）
  * 无 t 时 20.2s 零帧后断开、无 close 帧；每 5.6s 发字面量 p 可保活
  * 客户端帧不会被广播（只读）
  * 本机有 HTTP 代理时务必直连（http_proxy_host=None）

用法：
  python3 ws_kj_push_unauth.py --host ws1.iqcukq-yu456o-mkfzl.work --port 22120 --t 3
  python3 ws_kj_push_unauth.py --host ws1.iqcukq-yu456o-mkfzl.work --port 22120 --t 3 --keep 60
依赖：pip install websocket-client
"""
import argparse
import ssl
import sys
import time

import websocket

UA = ("Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 "
      "(KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1")


def run(host, port, t, keep, timeout):
    url = f"wss://{host}:{port}/?t={t}"
    print(f"[*] {url}")
    ws = websocket.create_connection(
        url,
        header=[f"User-Agent: {UA}"],
        sslopt={"cert_reqs": ssl.CERT_NONE},
        timeout=timeout,
        http_no_proxy=None,          # 需要时改成 ['*']；有代理环境建议直接关代理
        http_proxy_host=None,
    )
    print("[+] headers:", ws.getheaders())
    print(f"[+] status={getattr(ws, 'status', '?')}")

    start = time.time()
    next_ping = start + 5.6
    frames = 0
    try:
        while True:
            now = time.time()
            if now - start > timeout:
                print("[*] recv timeout")
                break
            if keep and now >= next_ping:
                ws.send("p")            # 心跳保活，字面量 p
                next_ping = now + 5.6
                continue
            if keep and now - start > keep:
                print(f"[*] keep 时长 {keep}s 到，停止")
                break
            try:
                op, data = ws.recv_data()
            except Exception as e:
                print("[!] 断开:", e)
                break
            if op is None:
                break
            frames += 1
            body = data.decode("utf-8", "replace") if isinstance(data, bytes) else str(data)
            print(f"FRAME n={frames} t={time.time()-start:.2f}s opcode={op} len={len(body)}: {body[:400]}")
            if frames == 1 and op == 1:
                print("[+] 零鉴权成立：首帧即开奖快照")
    finally:
        try:
            ws.close()
        except Exception:
            pass
    print(f"[*] total frames={frames}")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--host", required=True, help="ws1.<hash>.work 等，不要带协议")
    ap.add_argument("--port", type=int, default=22120, choices=[22120, 22121, 22122])
    ap.add_argument("--t", default="3", help="彩种：1/3/4/5（必填，无 t 收不到数据）")
    ap.add_argument("--keep", type=int, default=0, help="持续秒数，0=收到首帧后再等 timeout")
    ap.add_argument("--timeout", type=int, default=15)
    a = ap.parse_args()
    try:
        run(a.host, a.port, a.t, a.keep, a.timeout)
    except Exception as e:
        print("[!] 握手失败:", e)
        sys.exit(1)


if __name__ == "__main__":
    main()