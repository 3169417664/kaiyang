#!/usr/bin/env python3
# MySQL 3306 未认证 greeting 读取器：只读，不发任何登录/口令包。
# 判据：connect 后服务端主动下发 protocol=10 初始握手，包内明文含 server version。
# 用法：python3 mysql_3306_greeting_probe.py <IP> [PORT]
import socket, sys, binascii

IP = sys.argv[1] if len(sys.argv) > 1 else "127.0.0.1"
PORT = int(sys.argv[2]) if len(sys.argv) > 2 else 3306
TIMEOUT = 5

def probe(ip, port):
    out = {}
    try:
        s = socket.create_connection((ip, port), timeout=TIMEOUT)
        out["tcp"] = "open"
        s.settimeout(TIMEOUT)
        data = b""
        try:
            data = s.recv(4096)
        except socket.timeout:
            out["note"] = "connect ok but no data in %ss" % TIMEOUT
        s.close()
        out["len"] = len(data)
        out["hex"] = binascii.hexlify(data).decode()
        out["text"] = data.decode("utf-8", "replace")
        # 解析：3 字节小端包长 + 1 字节 seq + 1 字节 protocol version
        if len(data) >= 5:
            out["pkt_len"] = int.from_bytes(data[0:3], "little")
            out["seq"] = data[3]
            out["protocol"] = data[4]
            if data[4] == 0x0a:
                end = data.find(b"\x00", 5)
                if end > 5:
                    out["server_version"] = data[5:end].decode("utf-8", "replace")
                if b"mysql_native_password" in data:
                    out["auth_plugin"] = "mysql_native_password"
                elif b"caching_sha2_password" in data:
                    out["auth_plugin"] = "caching_sha2_password"
        return out
    except Exception as e:
        out["err"] = repr(e)
        return out

if __name__ == "__main__":
    r = probe(IP, PORT)
    for k in ("tcp", "err", "note", "len", "pkt_len", "seq", "protocol",
              "server_version", "auth_plugin", "hex", "text"):
        if k in r:
            print("%-15s= %r" % (k, r[k]))
    print()
    if r.get("protocol") == 10:
        print("[+] MySQL protocol=10 greeting received WITHOUT authentication ->")
        print("    3306 login surface is exposed (no source whitelist)")
        print("    server_version =", r.get("server_version"),
              " auth_plugin =", r.get("auth_plugin"))
    elif b"is not allowed to connect" in r.get("text", "").encode("utf-8", "replace"):
        print("[-] Received ERR 'Host ... is not allowed to connect' -> source IP whitelist in place")
    else:
        print("[?] Inconclusive: verify with same-host positive control (443) and retry 2-3 times")
