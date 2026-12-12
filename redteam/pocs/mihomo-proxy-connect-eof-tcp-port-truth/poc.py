#!/usr/bin/env python3
# 经 mihomo HTTP CONNECT 代理做真实 TCP 端口判活：CONNECT 本地永远 200（假成功），
# 真活判据 = 建隧道后看隧道行为：
#   远端拒连 -> mihomo 立即关闭隧道（recv EOF，典型 <1s）= REFUSED
#   真开放   -> 静默保持直到超时（可发 probe 收 banner）= ACCEPT
# 用法：python3 proxy_probe.py <port> [raw|http|redis|devtools]
import socket, sys, time
PROXY=("127.0.0.1",7890); TARGET="161.33.169.155"
def probe(port, probe_bytes=b"", wait=3.0):
    s=socket.create_connection(PROXY,timeout=6)
    s.sendall(f"CONNECT {TARGET}:{port} HTTP/1.1\r\nHost: {TARGET}:{port}\r\n\r\n".encode())
    resp=b""
    while b"\r\n\r\n" not in resp:
        c=s.recv(4096)
        if not c: break
        resp+=c
    if b" 200 " not in resp.split(b"\r\n")[0]: return ("REFUSED", resp[:80])
    banner=b""; eof=False; t0=time.time(); s.settimeout(wait)
    if probe_bytes: s.sendall(probe_bytes)
    try:
        while len(banner)<2048:
            c=s.recv(4096)
            if not c: eof=True; break
            banner+=c
    except socket.timeout: pass
    dt=time.time()-t0
    if eof and not banner: return ("REFUSED", f"tunnel closed after {dt:.2f}s")
    return ("ACCEPT", banner[:1024].decode(errors="replace") or f"<silent open {dt:.1f}s>")
if __name__=="__main__":
    print(probe(int(<REDACTED>[1]), {"http":b"GET / HTTP/1.0\r\n\r\n"}.get(<REDACTED>[2] if len(<REDACTED>)>2 else "", b"")))