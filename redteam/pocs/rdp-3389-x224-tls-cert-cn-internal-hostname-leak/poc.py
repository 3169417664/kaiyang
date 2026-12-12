#!/usr/bin/env python3
# rdp_probe.py <host> [port]
# 目的: 1) 用 X.224 协商证明是真 RDP  2) 同连接 TLS 握手取自签证书 CN/SAN（内部主机名）
# 只读、零凭据、不动口令面。依赖: 标准库 (+ cryptography 可选, 没有则调 openssl)
import socket, ssl, sys, hashlib, subprocess, tempfile, os

CR = bytes.fromhex("030000130ee00000000000") + bytes.fromhex("0100080002000000")
#   ^ TPKT(03000013) | X.224 CR(0ee00000000000) | RDP_NEG_REQ(type=01 flags=00 len=08 requested=02 HYBRID)

def probe(host, port=3389, timeout=8):
    s = socket.create_connection((host, port), timeout)
    s.settimeout(timeout)
    s.sendall(CR)
    resp = s.recv(1024)
    print("[X224]", resp.hex())
    if not resp.startswith(bytes.fromhex("030000")):
        print("[!] 非 TPKT 响应 —— 可能不是 RDP")
        return
    # RDP_NEG_RSP: 02 <flags> 08 00 <selectedProtocol LE>
    sel = None
    i = resp.find(bytes.fromhex("02000800"))
    if i < 0:
        i = resp.find(bytes.fromhex("020008"))
    if i >= 0 and len(resp) >= i + 8:
        sel = int.from_bytes(resp[i+4:i+8], "little")
        print(f"[NEG] selectedProtocol={sel}  (0=仅RDP 1=SSL 2=HYBRID 3=HYBRID_EX)")
    if sel == 0:
        print("[!] 服务器未提供 TLS/SSL 层，无法取证书；仅能证明 RDP 暴露")
        return

    ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_CLIENT)
    ctx.check_hostname = False
    ctx.verify_mode = ssl.CERT_NONE
    try:
        ctx.minimum_version = ssl.TLSVersion.TLSv1_2
    except Exception:
        pass
    try:
        tls = ctx.wrap_socket(s, server_hostname=host)
    except Exception as e:
        print("[!] TLS 握手失败（可能强制 NLA/被拦截）:", e)
        return
    der = tls.getpeercert(binary_form=True)
    print("[TLS]", tls.version(), tls.cipher()[0])
    print("[CERT] size=%d sha256=%s" % (len(der), hashlib.sha256(der).hexdigest()))
    out = os.path.join(os.getcwd(), "rdp_cert.der")
    open(out, "wb").write(der)
    print("[CERT] DER ->", out)

    try:
        from cryptography import x509
        c = x509.load_der_x509_certificate(der)
        def n(name):
            try:
                return name.get_attributes_for_oid(x509.oid.NameOID.COMMON_NAME)[0].value
            except Exception:
                return None
        print("[CERT] subject CN =", n(c.subject))
        print("[CERT] issuer  CN =", n(c.issuer))
        try:
            san = c.extensions.get_extension_for_class(x509.SubjectAlternativeName)
            print("[CERT] SAN =", san.value.get_values_for_type(x509.DNSName))
        except Exception:
            pass
        print("[CERT] notBefore/After =", c.not_valid_before_utc, c.not_valid_after_utc)
    except ImportError:
        subprocess.run(["openssl", "x509", "-inform", "DER", "-in", out, "-noout",
                        "-subject", "-issuer", "-dates", "-fingerprint", "-sha256"])
    tls.close()

if __name__ == "__main__":
    h = sys.argv[1]; p = int(sys.argv[2]) if len(sys.argv) > 2 else 3389
    probe(h, p)