#!/usr/bin/env python3
"""MQTT over WSS 匿名凭据常驻监听器（每 45s 自动重取凭据 + 断线重连）
依赖: websocket-client；同目录 mq.py（connect_pkt/sub_pkt/parse_pub/conn）
产物: events.jsonl（一行一个解析后的会员事件）/ daemon.log / daemon.pid
"""
import sys, json, time, subprocess, os, signal

BASE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, BASE)
from mq import conn, sub_pkt, parse_pub

# 改这里：精确 topic，不能用通配符（'#' / 'topic/#' 会被 broker 强断）
TOPICS = ['topic/topic_100_r_14751309', 'topic/topic_100_r_15062815']
# 改这里：站点的匿名凭据接口（本例为 KK 签名网关 + 反斜杠绕 WAF，见 kb:kk-gateway-*）
CRED_CMD = ['python3', '/path/to/kk_call.py', '/api/game/chatroom/anonymous/v1/baseParameters', '{}']
IM_HOST = 'im.knoenne.com'


def fresh_cred():
    d = json.loads(subprocess.run(CRED_CMD, capture_output=True, text=True, timeout=40).stdout)['data']
    json.dump(d, open(f'{BASE}/cred_live.json', 'w'))
    return d


def run():
    log = open(f'{BASE}/daemon.log', 'a'); ev = open(f'{BASE}/events.jsonl', 'a')
    while True:
        try:
            d = fresh_cred()
            ws, ack = conn(IM_HOST, d['username'], d['password'], d['clientId'], keepalive=30)
            ws.send_binary(sub_pkt(1, TOPICS, 0)); time.sleep(0.5)
            sub = ws.recv()
            log.write(f'{time.strftime("%F %T")} CONNACK={ack.hex()} SUBACK={sub.hex()}\n'); log.flush()
            ws.settimeout(90)
            while True:
                try:
                    m = ws.recv()
                except Exception:
                    break
                if not isinstance(m, bytes):
                    continue
                if (m[0] >> 4) != 3:   # 非 PUBLISH（断连前常见），记下来判断 broker 行为
                    log.write(f'{time.strftime("%F %T")} pkt{m[0]>>4} {m[:40].hex()}\n'); log.flush(); continue
                topic, pl = parse_pub(m)
                try: j = json.loads(pl)
                except Exception: continue
                dd = (j.get('content') or {}).get('data') or {}
                ev.write(json.dumps({'ts': time.strftime('%F %T'), 'topic': topic,
                    'msgType': (j.get('content') or {}).get('msgType'),
                    'username': dd.get('username'), 'userId': dd.get('userId'),
                    'siteId': dd.get('siteId'), 'siteSeries': dd.get('siteSeries'),
                    'level': dd.get('level'), 'avatar': dd.get('userAvatar'),
                    'venue': dd.get('venueName'), 'siteName': dd.get('siteName'),
                    'greeting': dd.get('greeting'), 'raw': j}, ensure_ascii=False) + '\n')
                ev.flush()
        except Exception as e:
            log.write(f'{time.strftime("%F %T")} ERR {type(e).__name__} {e}\n'); log.flush()
            time.sleep(5)


if __name__ == '__main__':
    cmd = sys.argv[1] if len(sys.argv) > 1 else 'status'
    pidf = f'{BASE}/daemon.pid'
    if cmd == 'start':
        if os.fork() == 0:
            os.setsid(); open(pidf, 'w').write(str(os.getpid())); run()
        time.sleep(1); print('started', open(pidf).read().strip())
    elif cmd == 'stop':
        pid = int(open(pidf).read().strip()); os.kill(pid, signal.SIGKILL); os.remove(pidf); print('killed', pid)
    else:
        print(open(pidf).read().strip() if os.path.exists(pidf) else 'not running')

# 边界判据（实测）：
#   SUBSCRIBE '#' / 'topic/#' / 'user_exclusive_100_#'        -> 直接断连
#   SUBSCRIBE 'topic/topic_100_r_#' / 'global_topic_100'      -> SUBACK granted=0 但无投递
#   CONNECT 换他人 username 或篡改 password                    -> CONNACK 20 02 00 05 后断连
# 结论：漏洞 = 匿名凭据免费发放 + 读 ACL 不按房间授权；不是完全免认证。