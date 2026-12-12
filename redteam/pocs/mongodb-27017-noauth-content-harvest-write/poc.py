#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
mongo_opmsg_min.py —— 无依赖(仅 python3 标准库) 的单文件 MongoDB OP_MSG 客户端。
用途：在受限执行点（k8s pod / 容器 / 无 mongo 客户端、无 pymongo 的机器）上，
      对 27017 裸 TCP 直发 OP_MSG，完成"无认证"定性与只读/受控写测试。
协议要点：header(16B: len, reqId, respTo, opCode=2013) + flagBits(4B=0)
          + section kind 0x00 + 一个 BSON 文档（命令名必须是第一个 key，$db 可放任意位置）。
无认证判据：listDatabases / find 直接返回 ok:1，无 NOAUTH(13) / Unauthorized。
纪律：先只读；写测试只在业务库建独立集合、插入标记文档、读回、立即 drop 清理。

用法：
  python3 mongo_opmsg_min.py <host> [port] dbs
  python3 mongo_opmsg_min.py <host> [port] count   <db> <coll>
  python3 mongo_opmsg_min.py <host> [port] sample  <db> <coll> [n]
  python3 mongo_opmsg_min.py <host> [port] grep    <db> <coll> <regex> [limit]
  python3 mongo_opmsg_min.py <host> [port] wtest   <db> <tag>
"""
import socket
import struct
import sys
import datetime


# ---------------- BSON encode ----------------
def bson_encode(doc):
    out = b''
    for k, v in doc.items():
        key = k.encode('utf-8') + b'\x00'
        if isinstance(v, bool):
            out += b'\x08' + key + (b'\x01' if v else b'\x00')
        elif isinstance(v, int):
            if -2 ** 31 <= v < 2 ** 31:
                out += b'\x10' + key + struct.pack('<i', v)
            else:
                out += b'\x12' + key + struct.pack('<q', v)
        elif isinstance(v, float):
            out += b'\x01' + key + struct.pack('<d', v)
        elif isinstance(v, str):
            e = v.encode('utf-8')
            out += b'\x02' + key + struct.pack('<i', len(e) + 1) + e + b'\x00'
        elif isinstance(v, dict):
            out += b'\x03' + key + bson_encode(v)
        elif isinstance(v, (list, tuple)):
            out += b'\x04' + key + bson_encode({str(i): x for i, x in enumerate(v)})
        elif isinstance(v, datetime.datetime):
            ms = int(v.timestamp() * 1000)
            out += b'\x09' + key + struct.pack('<q', ms)
        elif v is None:
            out += b'\x0a' + key
        else:
            raise TypeError('bson_encode: unsupported %r (%s)' % (v, type(v)))
    body = out + b'\x00'
    return struct.pack('<i', len(body) + 4) + body


# ---------------- BSON decode ----------------
def _cstr(buf, i):
    j = buf.index(b'\x00', i)
    return buf[i:j].decode('utf-8', 'replace'), j + 1


def bson_decode(buf, i=0):
    (size,) = struct.unpack_from('<i', buf, i)
    end = i + size
    i += 4
    doc = {}
    while i < end - 1:
        t = buf[i]
        i += 1
        name, i = _cstr(buf, i)
        if t == 0x01:
            (v,) = struct.unpack_from('<d', buf, i); i += 8
        elif t == 0x02:
            (n,) = struct.unpack_from('<i', buf, i); i += 4
            v = buf[i:i + n - 1].decode('utf-8', 'replace'); i += n
        elif t in (0x03, 0x04):
            v, i = bson_decode(buf, i)
            if t == 0x04:
                v = [v[k] for k in sorted(v, key=lambda x: int(x))]
        elif t == 0x05:
            (n,) = struct.unpack_from('<i', buf, i); i += 4
            _sub = buf[i]; i += 1
            v = buf[i:i + n]; i += n
        elif t == 0x07:
            v = buf[i:i + 12].hex(); i += 12
        elif t == 0x08:
            v = bool(buf[i]); i += 1
        elif t == 0x09:
            (ms,) = struct.unpack_from('<q', buf, i); i += 8
            v = datetime.datetime.utcfromtimestamp(ms / 1000.0).isoformat()
        elif t == 0x0a:
            v = None
        elif t == 0x0b:
            p, i = _cstr(buf, i)
            o, i = _cstr(buf, i)
            v = '/' + p + '/' + o
        elif t == 0x10:
            (v,) = struct.unpack_from('<i', buf, i); i += 4
        elif t == 0x11:
            (v,) = struct.unpack_from('<Q', buf, i); i += 8
        elif t == 0x12:
            (v,) = struct.unpack_from('<q', buf, i); i += 8
        elif t == 0x13:
            v = buf[i:i + 16].hex(); i += 16
        elif t in (0x06, 0xff, 0x7f):
            v = None
        else:
            raise ValueError('bson_decode: unknown type 0x%02x at %d (name=%s)' % (t, i, name))
        doc[name] = v
    return doc, end


# ---------------- OP_MSG ----------------
OP_MSG = 2013


def _recv_exact(sock, n):
    buf = b''
    while len(buf) < n:
        chunk = sock.recv(n - len(buf))
        if not chunk:
            raise ConnectionError('peer closed after %d/%d bytes' % (len(buf), n))
        buf += chunk
    return buf


def op_msg(host, port, cmd_doc, timeout=10, req_id=1):
    payload = struct.pack('<I', 0) + b'\x00' + bson_encode(cmd_doc)
    header = struct.pack('<iiii', 16 + len(payload), req_id, 0, OP_MSG)
    s = socket.create_connection((host, port), timeout=timeout)
    try:
        s.sendall(header + payload)
        (mlen, _rid, _rto, opcode) = struct.unpack('<iiii', _recv_exact(s, 16))
        body = _recv_exact(s, mlen - 16)
    finally:
        s.close()
    if opcode != OP_MSG:
        raise ValueError('unexpected opCode %d (OP_COMPRESSED? 协商压缩后才会出现)' % opcode)
    flags = struct.unpack_from('<I', body, 0)[0]
    kind = body[4]
    if kind != 0:
        raise ValueError('unexpected section kind 0x%02x (kind1=document sequence)' % kind)
    doc, _ = bson_decode(body, 5)
    if flags & 1:
        raise ValueError('checksum present, not handled')
    return doc


def short(doc, n=200):
    s = str(doc)
    return s if len(s) <= n else s[:n] + '...'


def main(argv):
    if len(argv) < 4:
        print(__doc__)
        return 2
    host, port = argv[1], int(argv[2])
    action = argv[3]

    if action == 'dbs':
        r = op_msg(host, port, {'listDatabases': 1, '$db': 'admin'})
        print('ok=%s totalSizeMb=%s' % (r.get('ok'), r.get('totalSizeMb')))
        for d in r.get('databases', []):
            print('  %-24s empty=%s sizeOnDisk=%s' % (d.get('name'), d.get('empty'), d.get('sizeOnDisk')))
        return 0

    if action == 'count':
        db, coll = argv[4], argv[5]
        r = op_msg(host, port, {'count': coll, '$db': db})
        print('count(%s.%s) n=%s ok=%s' % (db, coll, r.get('n'), r.get('ok')))
        return 0

    if action == 'sample':
        db, coll = argv[4], argv[5]
        n = int(argv[6]) if len(argv) > 6 else 5
        r = op_msg(host, port, {'aggregate': coll,
                                'pipeline': [{'$sample': {'size': n}}],
                                'cursor': {}, '$db': db})
        cur = r.get('cursor', {})
        batch = cur.get('firstBatch', [])
        print('ok=%s returned=%d' % (r.get('ok'), len(batch)))
        for d in batch:
            print('  ' + short(d, 500))
        return 0

    if action == 'grep':
        db, coll, regex = argv[4], argv[5], argv[6]
        limit = int(argv[7]) if len(argv) > 7 else 8
        r = op_msg(host, port, {'find': coll,
                                'filter': {'payload.content': {'$regex': regex}},
                                'limit': limit, 'batchSize': limit, '$db': db})
        cur = r.get('cursor', {})
        batch = cur.get('firstBatch', [])
        print('ok=%s hits=%d' % (r.get('ok'), len(batch)))
        for d in batch:
            print('  ' + short(d, 400))
        return 0

    if action == 'wtest':
        db, tag = argv[4], argv[5]
        coll = 'zzprobe_' + tag
        print('create:', op_msg(host, port, {'create': coll, '$db': db}).get('ok'))
        print('insert:', op_msg(host, port, {'insert': coll, 'documents': [{'zz': tag}], '$db': db}).get('ok'))
        r = op_msg(host, port, {'find': coll, 'filter': {}, 'limit': 5, '$db': db})
        print('readback:', short(r.get('cursor', {}).get('firstBatch', [])))
        print('drop:', op_msg(host, port, {'drop': coll, '$db': db}).get('ok'))
        return 0

    print('unknown action: ' + action)
    return 2


if __name__ == '__main__':
    sys.exit(main(sys.argv))