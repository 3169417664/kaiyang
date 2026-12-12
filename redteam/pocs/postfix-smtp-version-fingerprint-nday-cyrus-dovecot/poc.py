#!/usr/bin/env python3
# 远程 Postfix SMTP 指纹与 N-day 判据（只做只读/非投递探测）
import socket, time, sys, base64
HOST = sys.argv[1] if len(sys.argv) > 1 else '203.161.61.2'
PORT = int(sys.argv[2]) if len(sys.argv) > 2 else 25
SRC  = sys.argv[3] if len(sys.argv) > 3 else None   # 例: 192.168.2.101，绕过 TUN 伪响应

def conn():
    s = socket.socket(); s.settimeout(8)
    if SRC: s.bind((SRC, 0))
    s.connect((HOST, PORT)); return s

def rd(s, wait=1.2):
    s.settimeout(wait); d = b''
    while True:
        try:
            c = s.recv(4096)
            if not c: break
            d += c
            L = [l for l in d.split(b'\r\n') if len(l) >= 4]
            if L and L[-1][:3].isdigit() and L[-1][3:4] == b' ': break
        except socket.timeout:
            break
    return d

s = conn(); print('BANNER:', rd(s))
s.sendall(b'EHLO probe.local\r\n'); time.sleep(0.5)
ehlo = rd(s).decode('utf-8','replace'); print('EHLO:\n' + ehlo)
# 判据1: CHUNKING/BDAT => Postfix >= 3.4.0
s.sendall(b'MAIL FROM:<probe@example.com>\r\n'); time.sleep(0.3); print('MAIL:', rd(s))
s.sendall(b'RCPT TO:<root@localhost>\r\n'); time.sleep(0.3); print('RCPT:', rd(s))
s.sendall(b'BDAT 0 LAST\r\n'); time.sleep(0.5); print('BDAT:', rd(s))
s.sendall(b'QUIT\r\n'); s.close()

# 判据2: 未认证 pipelining（另起连接，不发 EHLO）——3.9+ 默认会立即断开
s = conn(); print('BANNER2:', rd(s))
s.sendall(b'MAIL FROM:<pipel@example.com>\r\nRCPT TO:<root@localhost>\r\n')
time.sleep(0.8); print('PIPELINED(no EHLO):', rd(s))
s.sendall(b'QUIT\r\n'); s.close()

# 判据3（仅 587/25 且确认可承受 1 次失败）: SASL 后端
# 小写 authentication failure / no mechanism available => Cyrus SASL/saslauthd
# 大写 Authentication failure. => Dovecot SASL
s = conn(); print('BANNER3:', rd(s))
s.sendall(b'EHLO probe.local\r\n'); time.sleep(0.4); rd(s)
cred = base64.b64encode(b'\x00probe_user\x00wrong_pass_zzq').decode()
s.sendall(('AUTH PLAIN %s\r\n' % cred).encode()); time.sleep(1.0)
print('AUTH PLAIN:', rd(s, wait=2.0))
s.sendall(b'QUIT\r\n'); s.close()
