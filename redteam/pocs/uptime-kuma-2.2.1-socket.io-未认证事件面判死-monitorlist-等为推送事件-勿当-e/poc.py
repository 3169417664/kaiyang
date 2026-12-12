#!/usr/bin/env python3
# Uptime Kuma 2.2.1 未认证 socket.io 只读事件判据（正确版）
# 陷阱：monitorList/notifications/settings/statusPageList/heartbeatList 是服务端推送事件，客户端从不 emit
import os, json, time, ssl, re
for _k in ("HTTP_PROXY","HTTPS_PROXY","http_proxy","https_proxy","ALL_PROXY","all_proxy"):
    os.environ.pop(_k, None)
import websocket

UA = os.environ.get("ARTEX_UA", "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36")
PROBES = [("getMonitorList", []), ("getTags", []), ("getMaintenanceList", []),
          ("getDatabaseSize", []), ("getStatusPage", ["nope-not-exist"])]
CTL    = [("needSetup", [])]   # 匿名白名单对照，预期 43x[false]


def netloc(h, p):
    return "%s:%d" % (h, p) if p else h


def drain(s, sec, sink):
    end = time.time() + sec
    while time.time() < end:
        s.settimeout(max(0.3, end - time.time()))
        try: m = s.recv()
        except Exception: break
        if not m: continue
        if m[:1] == "2":
            try: s.send("3")
            except Exception: break
            continue
        sink.append(m)


def run(host, port=None, scheme="https"):
    nl = netloc(host, port)
    url = "%s://%s/socket.io/?EIO=4&transport=websocket" % ("wss" if scheme == "https" else "ws", nl)
    s = websocket.create_connection(url, timeout=15, header=["User-Agent: " + UA],
                                    origin="%s://%s" % (scheme, nl),
                                    sslopt={"cert_reqs": ssl.CERT_NONE, "check_hostname": False})
    pre = []; drain(s, 5, pre); s.send("40"); drain(s, 3, pre)
    print("pre:", json.dumps(pre, ensure_ascii=False)[:300])
    for i, (ev, args) in enumerate(CTL + PROBES):
        if i: time.sleep(3.2)
        a = []; s.send('42%d' % (i + 1) + json.dumps([ev] + args)); drain(s, 8, a)
        print("%-20s %s" % (ev, json.dumps(a[:3], ensure_ascii=False)[:300]))
    s.close()


if __name__ == "__main__":
    import sys
    run(sys.argv[1], int(sys.argv[2]) if len(sys.argv) > 2 else None,
        "http" if len(sys.argv) > 2 else "https")