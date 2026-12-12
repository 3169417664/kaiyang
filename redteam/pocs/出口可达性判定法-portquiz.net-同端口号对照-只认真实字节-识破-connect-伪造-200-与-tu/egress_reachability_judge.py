import socket, base64, ssl, time

PROXY = ("127.0.0.1", 25100)          # 记录代理；换成你自己的 egress
AUTH = "Basic " + base64.b64encode(b"user:pass").decode()

def proxy_connect(host, port, t=40):
    s = socket.create_connection(PROXY, timeout=t); s.settimeout(t)
    s.sendall((f"CONNECT {host}:{port} HTTP/1.1\r\nHost: {host}:{port}\r\n"
               f"Proxy-Authorization: {AUTH}\r\n\r\n").encode())
    h = b""
    while b"\r\n\r\n" not in h and len(h) < 16384:
        d = s.recv(4096)
        if not d: break
        h += d
    head, _, rest = h.partition(b"\r\n\r\n")
    return s, head.split(b"\r\n")[0].decode("latin1"), rest

def drain(s, w=25):
    s.settimeout(w); b = b""
    while True:
        try: d = s.recv(8192)
        except socket.timeout: break
        except Exception as e: b += ("<ERR %s>" % e).encode(); break
        if not d: break
        b += d
    return b

# 0) fake-signal calibration: closed port must NOT look open
s, st, _ = proxy_connect("1.2.3.4", 1); print("closed-port CONNECT:", st)

# 1) same-port-number positive control (give 25-30s, portquiz replies late)
s, st, _ = proxy_connect("portquiz.net", 7000)
s.sendall(b"GET / HTTP/1.0\r\nHost: portquiz.net\r\n\r\n")
r = drain(s, 30); print("portquiz:7000 ->", len(r), r[:60])

# 2) cross-region high-port TLS control (CN DoT)
s, st, _ = proxy_connect("223.5.5.5", 853)
ctx = ssl._create_unverified_context(); ctx.check_hostname = False
ss = ctx.wrap_socket(s, server_hostname="dns.alidns.com")
print("223.5.5.5:853 TLS:", ss.version(), ss.getpeercert(binary_form=True)[:8].hex())

# 3) actual target protocol probe (Redis example)
s, st, _ = proxy_connect("TARGET", 7000)
s.sendall(b"AUTH <pass>\r\nPING\r\nINFO server\r\nCLUSTER NODES\r\n")
r = drain(s, 60); print("TARGET:7000 ->", len(r), repr(r[:200]))