def pg_ssl(host, port, timeout=12):
    import socket, ssl, struct
    s = socket.create_connection((host, port), timeout=timeout); s.settimeout(timeout)
    s.sendall(struct.pack("!II", 8, 80877103))      # SSLRequest
    d = s.recv(8)
    if d[:1] == b'S':
        ctx = ssl._create_unverified_context()
        return ctx.wrap_socket(s, server_hostname=host)
    return s

def startup(sock, user, database="postgres"):
    import struct
    params = b"user\x00"+user.encode()+b"\x00database\x00"+database.encode()+b"\x00\x00"
    body = struct.pack("!I", 196608) + params
    sock.sendall(struct.pack("!I", len(body)+4) + body)
    return sock.recv(512)   # b'R...SCRAM-SHA-256' = tenant OK ; b'E...tenant/user ... not found' = no tenant

def scram_try(host, port, user, pw):
    """returns 'AUTH-OK' or the server error message"""
    import socket, ssl, struct, hashlib, hmac, base64, os
    s = pg_ssl(host, port)
    # ... SASLInitialResponse: mech='SCRAM-SHA-256', client-first='n,,n=,r=<cnonce>'
    # server-first: r=<nonce>,s=<salt>,i=<iters>
    # client-final: c=biws,r=<nonce>,p=<proof>
    # proof = ClientKey XOR HMAC(SHA256(ClientKey), AuthMessage)
    return "see /Users/.../tasks/45/i7652/scram_try.py for full implementation"
