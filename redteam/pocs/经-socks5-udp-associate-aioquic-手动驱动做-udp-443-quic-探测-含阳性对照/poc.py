核心代码（完整可复用）：

# --- SOCKS5 UDP ASSOCIATE 通道 ---
import socket, struct
class SocksUdp:
    def __init__(self, ip, pt, u, pw, timeout=8.0):
        self.tcp = socket.create_connection((ip, pt), timeout=timeout); self.tcp.settimeout(timeout)
        self.tcp.sendall(b'\x05\x02\x00\x02'); assert self.tcp.recv(2) == b'\x05\x02'
        self.tcp.sendall(b'\x01'+bytes([len(u)])+u.encode()+bytes([len(pw)])+pw.encode()); assert self.tcp.recv(2) == b'\x01\x00'
        self.tcp.sendall(b'\x05\x03\x00\x01\x00\x00\x00\x00\x00\x00')
        hdr = self._recv_exact(10)
        assert hdr[1] == 0, 'udp assoc rep=%d' % hdr[1]
        if hdr[3] == 1:
            bip = socket.inet_ntoa(hdr[4:8]); bport = struct.unpack('!H', hdr[8:10])[0]
        else:  # atyp 3/4 略
            ln = hdr[4]; bip = hdr[5:5+ln].decode(); bport = struct.unpack('!H', hdr[5+ln:7+ln])[0]
        if bip in ('0.0.0.0','::'): bip = ip
        self.relay = (bip, bport)
        self.udp = socket.socket(socket.AF_INET, socket.SOCK_DGRAM); self.udp.settimeout(timeout)
    def send(self, dst_ip, dst_port, payload):
        self.udp.sendto(b'\x00\x00\x00\x01'+socket.inet_aton(dst_ip)+struct.pack('!H',dst_port)+payload, self.relay)
    def recv(self, timeout=3.0):
        self.udp.settimeout(timeout); data,_ = self.udp.recvfrom(65535)
        atyp = data[3]
        off = 4+4+2 if atyp==1 else (4+1+data[4]+2 if atyp==3 else 4+16+2)
        return socket.inet_ntoa(data[4:8]), struct.unpack('!H',data[off-2:off])[0], data[off:]

# --- QUIC 握手（手动驱动 aioquic，不需要 network transport）---
from aioquic.quic.configuration import QuicConfiguration
from aioquic.quic.connection import QuicConnection
def quic_handshake(chan, ip, port=443, sni='example.com', wait=6.0):
    cfg = QuicConfiguration(is_client=True, alpn_protocols=['h3']); cfg.server_name = sni
    cfg.verify_mode = 0; cfg.idle_timeout = 5.0
    conn = QuicConnection(configuration=cfg); now = time.time(); conn.connect((ip, port), now=now)
    for data, _ in conn.datagrams_to_send(now=now): chan.send(ip, port, data)
    recvd = []
    while time.time() < now + wait:
        try: r = chan.recv(timeout=1.5)
        except Exception: continue
        sip, sport, payload = r
        recvd.append(len(payload))
        conn.receive_datagram(payload, (sip, sport), now=time.time())
        for data, _ in conn.datagrams_to_send(now=time.time()): chan.send(ip, port, data)
    return {'handshake_complete': bool(getattr(conn,'_handshake_complete',False)), 'nrecv': len(recvd)}

# --- Version Negotiation 探针 ---
def vn_probe(chan, ip, port=443, wait=3.0):
    dcid=os.urandom(8); scid=os.urandom(8)
    pkt=b'\xc0'+b'\x0a\x0a\x0a\x0a'+bytes([8])+dcid+bytes([8])+scid
    chan.send(ip, port, pkt+b'\x00'*(1200-len(pkt)))
    try: return chan.recv(timeout=wait)
    except socket.timeout: return None

# 本任务实测数据（2026-11-04，GW-01..12 节点 222.167.186.81:6011 等，用户 lumi-ccl5s6qu5zl5）
# 阳性对照：1.1.1.1:443 → GW-02 握手成功；GW-06/09/11 的 VN 探针回 1200B Version Negotiation
# 目标 dev/staging/3.78.32.116/3.208.99.25/3.73.137.237/34.81.217.115 udp/443 → 全 0 回包，同刻 TCP/443 全 open