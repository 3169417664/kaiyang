#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
MySQL 3306 公网暴露 + 主机级 ACL 取证（只读，不尝试任何口令）

背景（实测样本）：
  5.196.45.229:3306 承载 dashboard/postback/static/smart/banners.<brand>.io 联盟追踪栈，
  端口对公网开放，服务端仅以来源主机白名单防护，非白名单出口在鉴权前收到 ERR 1130。

判据：能收到 MySQL 协议层回包，才算"真开放"；只看 TCP connect 成功会被中间设备伪开欺骗。

用法：
  python3 mysql_3306_acl_probe.py <HOST> [PORT]
  python3 mysql_3306_acl_probe.py 5.196.45.229 3306
"""
import socket
import struct
import sys

TIMEOUT = 6.0

# MySQL capability/protocol 常量
ER_HOST_NOT_PRIVILEGED = 1130   # Host 'x' is not allowed to connect to this MySQL server
ER_ACCESS_DENIED_ERROR = 1045   # Access denied for user
ER_HOST_IS_BLOCKED     = 1129   # Host 'x' is blocked because of many connection errors


def probe(host: str, port: int) -> int:
    s = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    s.settimeout(TIMEOUT)
    try:
        s.connect((host, port))
    except socket.timeout:
        print("[-] connect timeout  -> 端口被过滤 / 本机代理不放行 3306（先做阳性对照）")
        return 2
    except ConnectionRefusedError:
        print("[-] connection refused -> 端口关闭")
        return 2
    except Exception as e:
        print("[-] connect error: %r" % (e,))
        return 2

    try:
        data = s.recv(512)
    except socket.timeout:
        print("[-] connected but no data in %.0fs -> 疑似中间设备伪开 / 静默丢弃" % TIMEOUT)
        return 2
    except Exception as e:
        print("[-] recv error: %r" % (e,))
        return 2
    finally:
        s.close()

    if not data:
        print("[-] 0 bytes -> 非真实 MySQL，或被中间设备拦截")
        return 2

    print("[*] first packet %d bytes: %s" % (len(data), data[:64].hex(" ")))

    # MySQL packet: 3B length + 1B seq + payload
    if len(data) < 5:
        print("[-] 不足一个 MySQL 包头，响应不规范 -> 不可判定")
        return 2

    plen = int.from_bytes(data[0:3], "little")
    seq = data[3]
    payload = data[4:4 + plen]
    print("[*] packet_len=%d seq=%d payload_len=%d" % (plen, seq, len(payload)))
    if not payload:
        print("[-] payload 为空 -> 不可判定")
        return 2

    # 0xff = ERR packet
    if payload[0] == 0xFF:
        errcode = struct.unpack("<H", payload[1:3])[0]
        msg = payload[3:].decode("utf-8", "replace").strip("\x00")
        print("[+] MySQL ERR %d: %s" % (errcode, msg))
        if errcode == ER_HOST_NOT_PRIVILEGED:
            print("[=] 结论：端口真实开放，但来源主机不在白名单，鉴权前被拒。")
            print("    只能登记暴露事实；口令面无法测试（包到不了认证层）。")
            print("    升级路径：从白名单内主机（同机/同网段应用的 SSRF、配置读取、命令执行）发起。")
        elif errcode == ER_ACCESS_DENIED_ERROR:
            print("[=] 结论：已通过主机 ACL，口令错误 -> 可进入弱口令/爆破面。")
            print("    注：ERR1045 不消耗 max_connect_errors，可批量（参考 kb#511）。")
        elif errcode == ER_HOST_IS_BLOCKED:
            print("[=] 结论：该出口已被 max_connect_errors 封禁，换出口或等待解封。")
        else:
            print("[=] 结论：MySQL 协议存活，按错误码继续归类。")
        return 0

    # 0x0a = Server Greeting / HandshakeV10
    if payload[0] == 0x0A:
        i = payload.find(b"\x00", 1)
        ver = payload[1:i].decode("ascii", "replace") if i > 1 else "?"
        print("[+] MySQL Server Greeting, version=%s" % ver)
        print("[=] 结论：已通过主机 ACL，可继续版本识别 / 认证插件枚举 / 口令测试。")
        return 0

    print("[-] 非 MySQL 首包（0x%02x），可能是别的服务或中间设备 -> 换节点复核" % payload[0])
    return 2


def main():
    host = sys.argv[1] if len(sys.argv) > 1 else "5.196.45.229"
    port = int(sys.argv[2]) if len(sys.argv) > 2 else 3306
    print("[*] target tcp://%s:%d" % (host, port))
    sys.exit(probe(host, port))


if __name__ == "__main__":
    main()
