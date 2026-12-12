import socket, ssl, re, hashlib

def tls_http(ip, sni, host, path="/", timeout=15):
    """sni=None => 不发 SNI；返回 (status, len, sha1, headers)"""
    ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_CLIENT)
    ctx.check_hostname = False; ctx.verify_mode = ssl.CERT_NONE
    try: ctx.set_alpn_protocols(["http/1.1"])
    except Exception: pass
    raw = socket.create_connection((ip, 443), timeout=timeout); raw.settimeout(timeout)
    w = ctx.wrap_socket(raw, server_hostname=sni)      # None = no SNI
    req = ("GET %s HTTP/1.1\r\nHost: %s\r\nUser-Agent: Mozilla/5.0\r\n"
           "Accept: */*\r\nAccept-Encoding: identity\r\nConnection: close\r\n\r\n" % (path, host))
    w.sendall(req.encode())
    data = b""
    while True:
        try: c = w.recv(65536)
        except Exception: break
        if not c: break
        data += c
        if len(data) > 400000: break
    w.close()
    head, _, body = data.partition(b"\r\n\r\n")
    st = re.search(r"^HTTP/\S+\s+(\d+)", head.decode("utf-8", "replace"))
    return (st.group(1) if st else "000", len(body), hashlib.sha1(body).hexdigest(),
            head.decode("utf-8", "replace"))

if __name__ == "__main__":
    for ip in ("101.44.168.59", "101.44.168.105"):
        for sni in ("api.aivora.mobi", "62d2b9fa5b4346d591b7b70b7978d7df.vip1.huaweicloudwaf.com", None):
            try:
                print(ip, sni, tls_http(ip, sni, "api.aivora.mobi")[:3])
            except Exception as e:
                print(ip, sni, "TLS-FAIL", repr(e))