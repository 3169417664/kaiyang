#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""客户端自动更新检查 TCP 服务：4 字节 ASCII 版本字 → UPDATE 指令 oracle

用法:
  python3 update_tcp_version_oracle.py <IP> <PORT> 1669 1670 1671
  python3 update_tcp_version_oracle.py <IP> <PORT> 16691670      # 单连接内两个字

判据:
  - 发 "<v>" 得到 UPDATE ...(<v+1>)...   → 命中版本表（泄露更新主机/包名/MD5）
  - 得到 "FAIL"                          → 版本不在表内（服务存在)
  - 连接后 3.5s 静置无数据               → 服务端无 greeting，符合「客户端先发言」

协议特征（本族实测）:
  PC  侧: b"UPDATE <update-host> <dir>/<v+1>.exe"
  And 侧: b"UPDATE <pkgver> <v+1>.zip <32hex-md5> 0 \\x01 \\x01 \\x01 0 0 0"
  回包长度 = floor(发送字节数/4)*4；不足 4 字节 → 0 字节回包；无状态字流
"""
import socket
import sys
import time


def check_greeting(host, port, wait=3.5, timeout=6.0):
    """静置不发数据：0 字节 = 无 banner，符合客户端先发言的裸 TCP 协议"""
    s = socket.create_connection((host, port), timeout=timeout)
    s.settimeout(wait)
    try:
        data = s.recv(4096)
    except socket.timeout:
        data = b""
    s.close()
    print(f"[greeting] {host}:{port} 静置 {wait}s -> {len(data)}B {data!r}")
    return data


def probe(host, port, words, timeout=6.0, gap=4.5, recv_wait=0.4):
    """words: 每个元素必须是 4 字节的整数倍（可一次串多个版本字）"""
    s = socket.create_connection((host, port), timeout=timeout)
    s.settimeout(timeout)
    results = []
    for w in words:
        assert len(w) % 4 == 0, f"每个字必须 4 字节: {w!r}"
        s.sendall(w.encode())
        time.sleep(recv_wait)
        try:
            data = s.recv(8192)
        except socket.timeout:
            data = b""
        results.append((w, data))
        print(f"[{host}:{port}] <- {w!r} -> {len(data)}B {data!r}")
        time.sleep(gap)
    s.close()
    return results


def falsify(host, port):
    """证伪「HTTP 转发 / 长度前缀 / 行协议」：回包长度应恒为 floor(n/4)*4"""
    for n, payload in ((5, "\x00" * 5), (8, "\x00" * 8),
                       (40, "GET / HTTP/1.1\r\nHost: x\r\n\r\n" + "A" * 15)):
        try:
            probe(host, port, [payload], gap=4.5)
        except Exception as e:  # noqa: BLE001
            print(f"[falsify] {n}B 失败: {e}")


if __name__ == "__main__":
    if len(sys.argv) < 4:
        print(__doc__)
        sys.exit(1)
    host, port = sys.argv[1], int(sys.argv[2])
    check_greeting(host, port)
    probe(host, port, sys.argv[3:])
