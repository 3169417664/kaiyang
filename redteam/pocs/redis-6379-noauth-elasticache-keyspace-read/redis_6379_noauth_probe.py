#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
Redis :6379 无认证（requirepass / ACL 未启用）只读判定 PoC
适用：自建 Redis、AWS ElastiCache、阿里云 Tair 等一切 6379 明文 RESP 可达实例
用法：python redis_6379_noauth_probe.py <HOST> [PORT=6379] [TIMEOUT=6]

【前置条件】
  - 从一台能直连目标的机器执行（跳板机 / k8s pod / 内网 VPS）。
    桌面出口被代理或 TUN 劫持时，对不存在地址也可能"连上"并回假数据，
    因此必须先用不可达地址做阴性对照。
  - 不需要任何凭据；本脚本只发只读命令，不发 SET/DEL/CONFIG。

【判据】
  1) PING → +PONG                      => 没有进入认证阶段
  2) INFO server → redis_version / os / uptime_in_days / config_file
     ElastiCache 特征：os:Amazon ElastiCache、config_file:-、process_id:1
  3) INFO keyspace → db0:keys=N,expires=M（集群模式关闭时还有 db1..db15）
  4) DBSIZE → :N 且与 db0 keys 自洽
  补充：错误命令返回 -ERR unknown command 而不是 -NOAUTH，同样证明无认证。

【失败时的常见原因】
  -NOAUTH / -WRONGPASS   → 已开 requirepass 或 ACL，本结论不成立
  -DENIED ... protected mode → protected-mode 开启且未配 bind/密码，非回环被拒
  -LOADING / -MASTERDOWN → 实例状态异常，稍后重试
  连接超时               → 安全组/防火墙，不可判定为未授权
  收到疑似 SPA/HTML      → 端口上不是 Redis 或中间盒，换端口/换路径重扫

【等价 shell 一把梭】
  printf 'PING\r\n'          | timeout 6 nc -w3 <HOST> 6379
  printf 'INFO server\r\n'   | timeout 6 nc -w3 <HOST> 6379
  printf 'INFO keyspace\r\n' | timeout 6 nc -w3 <HOST> 6379
  printf 'DBSIZE\r\n'        | timeout 6 nc -w3 <HOST> 6379
"""
import re
import socket
import sys


def enc(*args):
    """RESP 数组编码：*N\\r\\n$len\\r\\narg\\r\\n..."""
    buf = b"*%d\r\n" % len(args)
    for a in args:
        a = a.encode()
        buf += b"$%d\r\n%s\r\n" % (len(a), a)
    return buf


def cmd(sock, line, idle=0.8):
    """发一条命令，按空闲超时收完整个回复（INFO 是 bulk reply，不能只看首行）"""
    sock.sendall(enc(*line.split()))
    sock.settimeout(idle)
    buf = b""
    while True:
        try:
            chunk = sock.recv(65535)
        except socket.timeout:
            break
        if not chunk:
            break
        buf += chunk
    return buf


def main():
    host = sys.argv[1] if len(sys.argv) > 1 else "127.0.0.1"
    port = int(sys.argv[2]) if len(sys.argv) > 2 else 6379
    timeout = float(sys.argv[3]) if len(sys.argv) > 3 else 6.0

    print("[*] target = %s:%d" % (host, port))
    try:
        s = socket.create_connection((host, port), timeout=timeout)
    except Exception as e:
        print("[!] connect failed: %r -> 可能被防火墙拦截，不可判定为未授权" % e)
        return 2
    s.settimeout(timeout)

    ping = cmd(s, "PING")
    print("[1] PING          -> %r" % ping[:60])
    if b"+PONG" not in ping:
        if b"NOAUTH" in ping or b"WRONGPASS" in ping:
            print("[!] 已启用认证(requirepass/ACL)，本结论不成立")
        else:
            print("[!] 非预期返回，先确认端口上是不是 Redis")
        s.close()
        return 3

    info = cmd(s, "INFO server", idle=1.0)
    print("[2] INFO server   -> %d bytes" % len(info))
    for key in (b"redis_version", b"redis_mode", b"os:", b"process_id",
                b"tcp_port", b"uptime_in_days", b"config_file"):
        m = re.search(rb"^" + re.escape(key) + rb".*$", info, re.M)
        if m:
            print("      " + m.group(0).decode("utf-8", "replace"))

    ks = cmd(s, "INFO keyspace", idle=1.0)
    print("[3] INFO keyspace -> %r" % ks[:300])
    dbs = re.findall(rb"db(\d+):keys=(\d+),expires=(\d+)", ks)
    if not dbs:
        print("      (keyspace 为空：实例可用但无数据，或权限/状态受限)")

    size = cmd(s, "DBSIZE")
    print("[4] DBSIZE        -> %r" % size[:40])

    # 错误命令判据：在认证前就被解析 => 无 AUTH 阶段
    err = cmd(s, "NOSUCHCMD_FOR_AUTHCHECK")
    print("[5] bogus cmd     -> %r" % err[:60])
    if b"unknown command" in err:
        print("      证明请求在认证阶段之前即被解析 => 无 requirepass/ACL")

    # 结论
    ok = b"+PONG" in ping and b"redis_version" in info
    print()
    print("[=] 判定: %s" % ("未授权访问成立（匿名可执行命令）" if ok else "不成立"))
    if dbs:
        total = sum(int(n) for _, n, _ in dbs)
        print("    可见键总量 = %d，库数 = %d" % (total, len(dbs)))
        print("    注意：本脚本不 SCAN/GET，键值内容需另行授权再取")

    s.close()
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())