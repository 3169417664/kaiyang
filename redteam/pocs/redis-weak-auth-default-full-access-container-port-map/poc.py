#!/usr/bin/env python3
# redis_weak_probe.py -- Redis 弱凭据验证 + 只权取证（全程只读）
#
# 用法:
#   python3 redis_weak_probe.py <host> <port> [pass_file] [--delay 3.2] [--max 50]
#
#   默认口令序列: redis root admin 123456 12345678 password
#   pass_file 每行一个口令，按顺序试，命中即停。
#   产物: redis_probe.jsonl（逐条 request/response，可直接当证据）
#
# 前置:
#   - 目标 Redis 端口可达（默认 6379，容器化部署常见宿主发布高位端口，如 6380）
#   - 无需任何凭据即可发起 AUTH；配额：单入口 <=50 次 / <=5 分钟，串行 >=3s
#
# 判据:
#   PING            -> -NOAUTH Authentication required.  认证开启且服务活
#   PING            -> +PONG                            无口令裸奔（另走无需认证直取面）
#   AUTH <错口令>    -> -WRONGPASS                       确实在校验口令（不是假命中）
#   AUTH <对口令>    -> +OK                              命中
#   新连接重放 AUTH -> +OK 且 PING -> +PONG 且 DBSIZE 为整数   独立复核通过
#   ACL LIST        -> user default on ... ~* &* +@all    全键空间/全频道/全命令
#   CONFIG GET requirepass/protected-mode/bind/rename-command
#                   -> 明文口令 / no / "" / 空            公网可达的全权限成立
#
# 红线（本脚本不实现，也不要用别的方式补）:
#   不发 CONFIG SET（dir/dbfilename/requirepass）、SAVE/BGSAVE、SLAVEOF/REPLICAOF、
#   MODULE LOAD、SHUTDOWN —— 写盘、写文件（SSH 公钥/cron）、主从复制面需单独授权。
#
# 必须直连，不要走 mitm/socks5:
#   代理的 CONNECT 200 / SOCKS5 握手成功都是"提前回成功"，会伪造连通性（假阴性/假阳性）。
#   判据只能是能否读到真实 RESP 回显，并配同主机已知可达端口的阳性对照。

import json
import socket
import sys
import time


def enc(*args):
    """把参数编码成 RESP 数组（*n / $len）。"""
    out = [b"*%d\r\n" % len(args)]
    for a in args:
        b = a.encode("utf-8") if isinstance(a, str) else a
        out.append(b"$%d\r\n" % len(b))
        out.append(b)
        out.append(b"\r\n")
    return b"".join(out)


def read_resp(f):
    """读一条 RESP 回复：+simple / -error / :int / $bulk / *array。"""
    t = f.read(1)
    if not t:
        return None
    if t in (b"+", b"-"):
        return (t + f.readline()).decode("utf-8", "replace").rstrip("\r\n")
    if t == b":":
        return int(f.readline())
    if t == b"$":
        n = int(f.readline())
        if n == -1:
            return None
        return f.read(n + 2)[:-2]
    if t == b"*":
        n = int(f.readline())
        if n == -1:
            return None
        return [read_resp(f) for _ in range(n)]
    return None


class Redis:
    def __init__(self, host, port, timeout=8.0):
        self.s = socket.create_connection((host, port), timeout=timeout)
        self.s.settimeout(timeout)
        self.f = self.s.makefile("rb")
        self.authed = False

    def cmd(self, *a):
        self.s.sendall(enc(*a))
        return read_resp(self.f)

    def close(self):
        for x in (self.f, self.s):
            try:
                x.close()
            except Exception:
                pass


def txt(v):
    return v.decode("utf-8", "replace") if isinstance(v, bytes) else v


def is_err(v):
    return isinstance(v, str) and v.startswith("-")


def main():
    if len(sys.argv) < 3:
        print("usage: redis_weak_probe.py <host> <port> [pass_file] [--delay 3.2] [--max 50]")
        sys.exit(2)
    host, port = sys.argv[1], int(sys.argv[2])
    rest, delay, maxn, pw_file = sys.argv[3:], 3.2, 50, None
    i = 0
    while i < len(rest):
        if rest[i] == "--delay":
            delay = float(rest[i + 1]); i += 2
        elif rest[i] == "--max":
            maxn = int(rest[i + 1]); i += 2
        else:
            pw_file = rest[i]; i += 1

    pwds = ["redis", "root", "admin", "123456", "12345678", "password"]
    if pw_file:
        pwds = [l.strip() for l in open(pw_file, encoding="utf-8") if l.strip()]
    pwds = pwds[:maxn]

    log = open("redis_probe.jsonl", "w", encoding="utf-8")

    def rec(**kw):
        line = json.JSONEncoder(ensure_ascii=False, default=txt).encode(kw)
        log.write(line + "\n")
        log.flush()
        print(line)

    # (1) 基线：认证是否开启 / 服务是否真的是 Redis
    try:
        c = Redis(host, port)
    except Exception as e:
        rec(step="connect", error=repr(e), conclusion="TCP 不可达；容器化部署请换宿主发布端口再试")
        log.close(); return

    banner = c.cmd("PING")
    rec(step="baseline", cmd="PING", resp=banner)

    if banner == "+PONG":
        rec(step="conclusion", verdict="noauth",
            note="无口令裸奔（+PONG）：走无需认证直取面，不属弱凭据验证")
        c.close(); log.close(); return
    if not (isinstance(banner, str) and "NOAUTH" in banner):
        rec(step="conclusion", verdict="not-redis-or-rewritten",
            note="非预期响应：可能非 Redis，或被中间设备/代理改写。停止，别继续猜口令")
        c.close(); log.close(); return

    # (2) 凭据验证：串行限速，命中即停（配额 <=50 次）
    hit, t0, tried = None, time.time(), 0
    for idx, p in enumerate(pwds, 1):
        r = c.cmd("AUTH", p)
        tried = idx
        rec(step="auth", n=idx, pwd=p, resp=r)
        if r == "+OK":
            hit = p
            break
        time.sleep(delay)
    c.close()

    if not hit:
        rec(step="conclusion", verdict="negative",
            note="弱凭据面阴性；额度用尽即停，勿扩字典",
            tried=tried, elapsed=round(time.time() - t0, 1))
        log.close(); return

    # (3) 独立连接复核（防客户端/连接状态缓存造成的假肯定）
    c = Redis(host, port)
    c.cmd("AUTH", hit)
    rec(step="recheck", ping=c.cmd("PING"), dbsize=c.cmd("DBSIZE"))

    # (4) 权限与配置定性（只读）
    rec(step="acl_whoami", resp=c.cmd("ACL", "WHOAMI"))
    rec(step="acl_list", resp=txt(c.cmd("ACL", "LIST")))

    for k in ("requirepass", "protected-mode", "bind", "rename-command",
              "dir", "dbfilename", "appendonly"):
        rec(step="config_get", key=k, resp=c.cmd("CONFIG", "GET", k))

    rec(step="info_server", resp=txt(c.cmd("INFO", "server")))
    rec(step="info_keyspace", resp=txt(c.cmd("INFO", "keyspace")))

    # (5) 键空间只读勘察：每 db <=2 轮 SCAN，不写不删
    for db in (0, 1, 2):
        r = c.cmd("SELECT", str(db))
        if is_err(r):
            break
        cur, keys = 0, []
        for _ in range(2):
            res = c.cmd("SCAN", str(cur), "COUNT", "100")
            if not isinstance(res, list) or len(res) != 2:
                break
            cur = int(res[0])
            keys += [txt(x) for x in res[1]]
            if cur == 0:
                break
        rec(step="scan", db=db, cursor=cur, keys=keys)
        for k in keys:
            ktype = txt(c.cmd("TYPE", k))
            rec(step="key", db=db, key=k, type=ktype, ttl=c.cmd("TTL", k))
            if ktype == "string":
                rec(step="get", db=db, key=k, value=txt(c.cmd("GET", k))[:512])

    rec(step="conclusion", verdict="weak-password-full-access",
        note="弱凭据成立：以 acl_list 是否 ~* &* +@all 与 config_get 的 protected-mode/bind 为准")
    c.close()
    log.close()


if __name__ == "__main__":
    main()