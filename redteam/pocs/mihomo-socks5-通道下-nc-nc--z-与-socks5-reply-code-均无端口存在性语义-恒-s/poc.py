import socket, struct, time, json

SH, SP = '127.0.0.1', 17890
REP = {0:'succeeded',1:'general-failure',2:'not-allowed',3:'network-unreachable',
       4:'host-unreachable',5:'connection-refused',6:'ttl-expired',7:'cmd-not-supported',
       8:'atyp-not-supported'}

def probe(ip, port, timeout=10, read_s=4.0):
    """mihomo SOCKS5 专用端口探针：只有实读字节才算开放。"""
    t0 = time.time()
    res = {'target': f'{ip}:{port}', 'rep': None, 'rep_name': None,
           't_connect_ms': None, 'bytes': 0, 'ascii': '', 'outcome': ''}
    try:
        s = socket.create_connection((SH, SP), timeout=timeout); s.settimeout(timeout)
    except Exception as e:
        res['outcome'] = 'socks-unreachable:' + repr(e); return res
    try:
        s.sendall(b'\x05\x01\x00')
        g = b''
        while len(g) < 2:
            c = s.recv(2 - len(g))
            if not c: break
            g += c
        if g[:2] != b'\x05\x00':
            res['outcome'] = 'greeting-fail'; return res
        s.sendall(b'\x05\x01\x00\x01' + bytes(int(x) for x in ip.split('.')) +
                  struct.pack('>H', port))
        hdr = b''
        while len(hdr) < 4:
            c = s.recv(4 - len(hdr))
            if not c: break
            hdr += c
        res['t_connect_ms'] = int((time.time() - t0) * 1000)
        if len(hdr) < 4:
            res['outcome'] = 'eof-in-reply'; return res
        rep, atyp = hdr[1], hdr[3]
        res['rep'], res['rep_name'] = rep, REP.get(rep, '?')
        n = 4 if atyp == 1 else 16 if atyp == 4 else 0
        if atyp == 3:
            l = s.recv(1); n = l[0] if l else 0
        body = b''
        while len(body) < n + 2:
            c = s.recv(n + 2 - len(body))
            if not c: break
            body += c
        if rep != 0:
            res['outcome'] = 'REJECTED(rep=%d %s)' % (rep, REP.get(rep)); return res
        # 注意：rep==0 不代表端口开放，必须实打实读字节
        s.sendall(b'GET / HTTP/1.1\r\nHost: %s\r\nUser-Agent: Mozilla/5.0 '
                  b'(Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) '
                  b'Chrome/131.0.0.0 Safari/537.36\r\nAccept: */*\r\nConnection: close\r\n\r\n'
                  % ip.encode())
        buf = b''; s.settimeout(read_s)
        try:
            while len(buf) < 4096:
                c = s.recv(4096)
                if not c: break
                buf += c
        except socket.timeout:
            pass
        res['bytes'] = len(buf)
        res['ascii'] = ''.join(chr(b) if 32 <= b < 127 else '.' for b in buf[:120])
        res['outcome'] = 'OPEN-READ-BYTES' if buf else 'NO-BYTES(filtered-or-closed)'
    except Exception as e:
        res['outcome'] = 'EXC:' + repr(e)
    finally:
        try: s.close()
        except Exception: pass
    return res


if __name__ == '__main__':
    import sys
    ports = [int(x) for x in sys.argv[2:]] or [8888, 8443, 10000, 2083, 2087, 2096, 9090, 3000, 8000, 9000]
    for p in ports:
        print(json.dumps(probe(sys.argv[1] if len(sys.argv) > 1 else '127.0.0.1', p), ensure_ascii=False))
        time.sleep(2)