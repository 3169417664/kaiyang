#!/usr/bin/env python3
# 公网 MySQL 暴露面取证：非默认端口 + 完整握手 + 无来源 ACL 判据
# 只用不存在的用户名 + 空口令，不猜任何口令、不读任何数据
#
# 用法: python3 mysql_expose_probe.py <host> <port>
# 依赖: 无（纯 socket）

import socket, struct, sys, hashlib

HOST, PORT = sys.argv[1], int(sys.argv[2])


def recv_packet(s):
    hdr = s.recv(4)
    if len(hdr) < 4:
        return None
    ln = hdr[0] | (hdr[1] << 8) | (hdr[2] << 16)
    buf = b''
    while len(buf) < ln:
        c = s.recv(ln - len(buf))
        if not c:
            break
        buf += c
    return buf


def lenenc(n):
    return bytes([n]) if n < 251 else b'\xfc' + struct.pack('<H', n)


# ── 1) 只收不发：拿 greeting，证明协议栈在跑（蜜罐/静态探针给不出这个结构）
s = socket.create_connection((HOST, PORT), 8)
g = recv_packet(s)
assert g and g[0] == 10, 'not a MySQL greeting'
ver_end = g.index(b'\x00', 1)
print('GREETING proto=%d ver=%s' % (g[0], g[1:ver_end].decode()))
caps = struct.unpack('<I', g[ver_end + 1:ver_end + 5])[0]
print('caps=0x%08x  CLIENT_SSL=%s' % (caps, bool(caps & 0x0800)))
s.close()

# ── 2) 完整走到认证环节（判据在此）
# 关键：用户名故意不存在、口令为空。得到 1045/28000 就说明：
#   a) TCP 之后 MySQL 协议栈完整可用，外部可一路打到账号口令校验；
#   b) 错误包回显真实客户端 IP ⇒ 没有前置代理/白名单在改写来源。
s = socket.create_connection((HOST, PORT), 8)
g = recv_packet(s)
ver_end = g.index(b'\x00', 1)
caps = struct.unpack('<I', g[ver_end + 1:ver_end + 5])[0]
# 跳过 server version / conn id / auth-plugin-data(part1) / filler / caps低2 / charset / status / caps高2 / auth len / reserved / salt
i = ver_end + 1 + 4 + 8 + 1 + 2 + 1 + 2 + 2 + 1 + 10
salt = g[i:g.index(b'\x00', i)]
i = g.index(b'\x00', i) + 1
plugin = g[i:] if i < len(g) else b'mysql_native_password'

USER = b'nonexistent_probe_zz9'
CLIENT = 0x0000ffff & ~0x0800  # 不开 SSL，保持最简；需要时置 0x0800
payload = struct.pack('<IIB', CLIENT, 16777216, 33) + b'\x00' * 23
payload += USER + b'\x00'
payload += b'\x00'                              # 空口令
payload += lenenc(len(USER)) and b''            # 占位，保持结构清晰
payload = struct.pack('<IIB', CLIENT, 16777216, 33) + b'\x00' * 23 + USER + b'\x00' + b'\x00'
payload += plugin.split(b'\x00')[0] + b'\x00'

s.sendall(struct.pack('<I', len(payload))[:3] + b'\x01' + payload)
r = recv_packet(s)
if r is None:
    print('NO RESPONSE (可能被来源 ACL 拦断 → 与"对公网开放"不符，需降级结论)')
    sys.exit(0)

seq, body = r[0], r[1:]
if body[0] == 0xff:
    code = struct.unpack('<H', body[1:3])[0]
    msg = body[3:]
    # sqlstate 标记 '#' 在 3..8
    state = msg[1:6].decode(errors='replace') if msg[:1] == b'#' else ''
    text = msg[6:] if msg[:1] == b'#' else msg
    print('AUTH_ERROR code=%d sqlstate=%s msg=%s' % (code, state, text.decode(errors='replace')))
    print('\n判读：')
    print('  1045/28000 + 回显我方真实 IP → 协议层可达、无来源 ACL（暴露面成立）')
    print("  1130 \"Host '<ip>' is not allowed\" → 存在 IP 白名单（应降级为'对特定网段开放'）")
    print('  出现结果集才是口令命中；1045 只是未命中基线')
else:
    print('非预期响应（可能出现结果集！立即停手并复核）:', body[:80])
s.close()