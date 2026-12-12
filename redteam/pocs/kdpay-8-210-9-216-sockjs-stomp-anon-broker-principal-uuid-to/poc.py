#!/usr/bin/env python3
# KDpay 网关 /websocket/public —— SockJS+STOMP 匿名 broker 探测 + /topic/service/online 业务事件捕获
# 用法:
#   python3 kdpay_sockjs_stomp_anon_broker.py 8.210.9.216            # broker ACL 四步判定
#   python3 kdpay_sockjs_stomp_anon_broker.py 8.210.9.216 capture 60 # 只读长窗抓 /topic/service/online
# 依赖: pip install websocket-client
# 合规: 只读。不要在真实业务 destination 上 SEND（capture 模式不发送任何业务帧）。
import os, sys, json, time, random, string, urllib.request
for k in ('HTTP_PROXY', 'HTTPS_PROXY', 'ALL_PROXY', 'http_proxy', 'https_proxy', 'all_proxy'):
    os.environ.pop(k, None)
os.environ['NO_PROXY'] = '*'
import websocket  # websocket-client

HOST = sys.argv[1] if len(sys.argv) > 1 else '8.210.9.216'
MODE = sys.argv[2] if len(sys.argv) > 2 else 'broker'
WIN  = int(sys.argv[3]) if len(sys.argv) > 3 else 60
TAG  = str(int(time.time()))
UA   = os.environ.get('ARTEX_UA', 'Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36')


def rnd(n=8):
    return ''.join(random.choice(string.ascii_lowercase + string.digits) for _ in range(n))


def frame(cmd, headers=None, body=''):
    h = ''.join('%s:%s\n' % (k, v) for k, v in (headers or {}).items())
    return cmd + '\n' + h + '\n' + body + '\x00'


class Session:
    """一条 SockJS raw websocket 连接 = 一个独立 Principal（uuid）"""
    def __init__(self, uuid):
        self.url = 'ws://%s/websocket/public/%03d/%s/websocket?uuid=%s&t=%d' % (
            HOST, random.randint(0, 999), rnd(8), uuid, int(time.time() * 1000))
        self.ws = websocket.create_connection(self.url, timeout=8,
                                              header=['User-Agent: %s' % UA],
                                              suppress_origin=True)
        self.ws.settimeout(0.5)
        hello = self.ws.recv()                      # SockJS 握手首帧，期望 'o'
        assert hello[:1] == 'o', 'unexpected sockjs hello: %r' % hello
        time.sleep(0.3)

    def send_stomp(self, cmd, headers=None, body=''):
        # SockJS raw websocket 客户端帧 = JSON 数组，元素是 STOMP 帧字符串
        self.ws.send(json.dumps([frame(cmd, headers, body)]))

    def connect(self):
        self.send_stomp('CONNECT', {'accept-version': '1.0,1.1,1.2', 'heart-beat': '0,0'})
        m = self.ws.recv()
        print('  <-', m[:300])
        assert 'CONNECTED' in m, 'CONNECT failed: %r' % m
        return m

    def subscribe(self, dest, sid='s0'):
        self.send_stomp('SUBSCRIBE', {'id': sid, 'destination': dest})

    def publish(self, dest, body):
        self.send_stomp('SEND', {'destination': dest,
                                 'content-type': 'text/plain',
                                 'content-length': str(len(body))}, body)

    def drain(self, seconds=4):
        out, t0 = [], time.time()
        while time.time() - t0 < seconds:
            try:
                out.append(self.ws.recv())
            except Exception:
                time.sleep(0.2)
        return out

    def close(self):
        try:
            self.ws.close()
        except Exception:
            pass


def probe_info():
    print('[0] GET /websocket/public/info')
    r = urllib.request.urlopen(urllib.request.Request(
        'http://%s/websocket/public/info' % HOST, headers={'User-Agent': UA}), timeout=10)
    print('  ', r.status, r.read().decode()[:200])


def mode_broker():
    probe_info()
    topic = '/topic/artex-selftest-' + TAG
    userd = '/user/topic/artex-usertest-' + TAG

    print('[1] A(uuid=sub) anon CONNECT + SUBSCRIBE %s' % topic)
    A = Session('artex-sub-' + TAG); A.connect(); A.subscribe(topic); time.sleep(0.8)

    print('[2] B(uuid=pub) anon CONNECT + SEND %s (cross-Principal publish)' % topic)
    B = Session('artex-pub-' + TAG); B.connect()
    time.sleep(2)                       # 单发间隔 >=2s，避免 WAF 限频
    B.publish(topic, 'artex-selftest-' + TAG)
    frames = A.drain(5)
    print('  A frames:', [f[:200] for f in frames])
    print('  => broker /topic no ACL:', any('MESSAGE' in f and ('artex-selftest-' + TAG) in f for f in frames))

    print('[3] A2(same uuid as A) SEND %s (shared /user namespace)' % userd)
    A2 = Session('artex-sub-' + TAG); A2.connect()
    time.sleep(2)
    A2.publish(userd, 'artex-A2-sameprincipal-' + TAG)
    frames = A.drain(5)
    print('  => /user shared by uuid:', any(('artex-A2-sameprincipal-' + TAG) in f for f in frames))

    print('[4] negative control: B (different uuid) SEND /user/topic/reply/777 and %s' % userd)
    time.sleep(2)
    B.publish('/user/topic/reply/777', 'artex-crossprincipal-777')
    time.sleep(2)
    B.publish(userd, 'artex-crossprincipal-userdest')
    frames = A.drain(6)
    print('  => /user isolated across Principal:', not any('artex-crossprincipal' in f for f in frames))

    for s in (A, A2, B):
        s.close()


def mode_capture():
    """只读：匿名订阅客服在线事件总线，统计服务端主动推送的业务消息。
    判据: body 含 uid/ip/area/userType=TOURISTS 且 content/id 非我方 payload（非 echo）。"""
    probe_info()
    uuid = 'artex-long-' + TAG
    ws = websocket.create_connection(
        'ws://%s/websocket/public/%03d/%s/websocket?uuid=%s&t=%d' % (
            HOST, random.randint(0, 999), rnd(8), uuid, int(time.time() * 1000)),
        timeout=8, header=['User-Agent: %s' % UA], suppress_origin=True)
    ws.settimeout(0.5)
    t0 = time.time()
    while time.time() - t0 < 6:
        try:
            m = ws.recv()
        except Exception:
            continue
        print('[L]', repr(m)[:600])
        if m == 'o':
            ws.send(json.dumps(['CONNECT\naccept-version:1.0,1.1,1.2\nheart-beat:0,0\n\n\x00']))
        if 'CONNECTED' in m:
            break
    time.sleep(2)
    ws.send(json.dumps(['SUBSCRIBE\nid:p0\ndestination:/topic/service/online\nreceipt:p0\n\n\x00']))
    time.sleep(2)
    # 阴性对照：这些 topic 一般无流量或无差别广播，用于排除"刷屏"误判
    for i, dst in enumerate(['/topic/order-notice', '/topic/presence',
                             '/topic/online', '/topic/user/online']):
        ws.send(json.dumps(['SUBSCRIBE\nid:c%d\ndestination:%s\nreceipt:c%d\n\n\x00' % (i, dst, i)]))
        time.sleep(2)
    hits, end = [], time.time() + WIN
    while time.time() < end:
        try:
            m = ws.recv()
        except Exception:
            time.sleep(0.2)
            continue
        print('[L]', repr(m)[:1200])
        if 'MESSAGE' in m and '/topic/service/online' in m:
            hits.append(m)
    try:
        ws.close()
    except Exception:
        pass
    out = []
    for m in hits:
        body = m.split('\\n\\n')[-1]
        try:
            j = json.loads(body.replace('\\"', '"'))
            # 脱敏：只留字段形状与长度，不留游客 uuid/IP 原值
            out.append({k: ('<%s:%d>' % (k.upper(), len(str(v))) if k in ('uid', 'ip', 'content') else v)
                        for k, v in j.items()})
        except Exception:
            out.append({'raw_head': body[:200]})
    print(json.dumps({'window_s': WIN, 'business_frames': len(hits), 'samples': out[:6]},
                     ensure_ascii=False, indent=1))
    print('=> /topic/service/online 匿名实时旁路客服游客会话事件:', len(hits) > 0)


if MODE == 'capture':
    mode_capture()
else:
    mode_broker()