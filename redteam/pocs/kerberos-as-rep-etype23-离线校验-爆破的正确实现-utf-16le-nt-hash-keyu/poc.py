import struct, hmac, hashlib
from Cryptodome.Hash import MD4
from Cryptodome.Cipher import ARC4
USAGE = struct.pack('<I', 8)  # Kerberos keyusage 3 -> MS usage 8

def check_pw(pw, cksum, edata2):
    nt = MD4.new(pw.encode('utf-16-le')).digest()
    ki = hmac.new(nt, USAGE, hashlib.md5).digest()
    ke = hmac.new(ki, cksum, hashlib.md5).digest()
    pt = ARC4.new(ke).decrypt(edata2)
    return hmac.compare_digest(hmac.new(ki, pt, hashlib.md5).digest(), cksum)