import socket, base64, json

PROXY = ("127.0.0.1", 21105)
AUTH = "Basic " + base64.b64encode(b"artex:<from-HTTPS_PROXY>").decode()

def connect_via_proxy(host, port, timeout=6.0):
    s = socket.create_connection(PROXY, timeout=timeout)
    req = ("CONNECT %s:%d HTTP/1.1\r\nHost: %s:%d\r\nProxy-Authorization: %s\r\n\r\n"
           % (host, port, host, port, AUTH)).encode()
    s.sendall(req)
    buf = b""
    s.settimeout(timeout)
    while b"\r\n\r\n" not in buf:
        b = s.recv(4096)
        if not b:
            break
        buf += b
    head, _, rest = buf.partition(b"\r\n\r\n")
    code = int(head.split(b"\r\n")[0].split()[1]) if head else 0
    return s, code, rest

def probe_mysql(host, port):
    s, code, rest = connect_via_proxy(host, port)
    if code != 200:
        return {"proxy": code}
    s.settimeout(6)
    try:
        data = s.recv(4096)
    except socket.timeout:
        data = b""
    # MySQL server speaks first: first payload byte after 4-byte header is 0x0a
    hit = len(data) >= 5 and data[4] == 0x0a
    return {"proxy": 200, "bytes": len(data), "mysql_greeting": hit,
            "version": data[5:60].split(b"\x00")[0].decode("latin-1", "replace") if hit else ""}