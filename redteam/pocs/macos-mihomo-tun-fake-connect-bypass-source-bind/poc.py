#!/usr/bin/env python3
# macOS: bypass mihomo/Clash TUN fake-connect by binding to physical NIC source addr
import ctypes, socket, struct
TARGET="137.220.221.13"; SRC="192.168.2.101"   # en1 的 IPv4
IFACE=b"en1"; IP_BOUND_IF=25
libc=ctypes.CDLL("libc.dylib",use_errno=True)
libc.if_nametoindex.restype=ctypes.c_uint; libc.if_nametoindex.argtypes=[ctypes.c_char_p]
IDX=libc.if_nametoindex(IFACE)
def conn(port, timeout=6.0):
    s=socket.socket(socket.AF_INET,socket.SOCK_STREAM); s.settimeout(timeout)
    s.setsockopt(socket.IPPROTO_IP, IP_BOUND_IF, struct.pack('i', IDX))  # 可选，源地址绑定通常已足够
    s.bind((SRC,0))
    s.connect((TARGET,port))   # closed -> ConnectionRefusedError errno 61
    return s
# 校验：先对"确定关闭"的随机高位端口取 RST，再对已知开放端口读 banner。
