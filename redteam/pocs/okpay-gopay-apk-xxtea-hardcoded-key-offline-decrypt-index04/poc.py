# =====================================================================
# 0) 取密文
#   通道 A（公网镜像，零认证）：
#   curl -sk -m 12 -o index04.raw.bin -w '%{http_code} %{size_download}\n' \
#        https://long11.oss163go.com/index04.html
#   # 期望 200 / ~16710B / text/html / 纯可打印 base64
#   # 同族镜像：long22.oss163go.com long33.oss163go.com asvlo.vspq492.com bireb.uetn962.com
#
#   通道 B（APK 离线）：
#   unzip -p <apk> assets/flutter_assets/assets/data/index04.html > index04.raw.bin
# =====================================================================

# 1) disasm.py —— 用 capstone 读 libapp.so .text，定位常量/调用点
import sys
from elftools.elf.elffile import ELFFile
from capstone import Cs, CS_ARCH_ARM64, CS_MODE_ARM

BIN = 'apk_libs/lib/arm64-v8a/libapp.so'
f = open(BIN, 'rb'); e = ELFFile(f)
txt = next(s for s in e.iter_sections() if s.name == '.text')
base = txt['sh_addr']; data = txt.data()
md = Cs(CS_ARCH_ARM64, CS_MODE_ARM); md.detail = True

def show(addr, n=120):
    off = addr - base
    print(f"===== disasm @ {addr:#x} (file off {txt['sh_offset']+off:#x}) =====")
    for i in md.disasm(data[off:off+n*4], addr):
        print(f"{i.address:#08x}: {i.mnemonic:8s} {i.op_str}")

if __name__ == '__main__':
    for a in sys.argv[1:]:
        show(int(a, 16))

# 期望在 0x4d511c/0x4d5188 附近看到 10 个 Smi 立即数
#   0x2e,0x46,0x88,0x22,0x18,0x58,0x12,0xb0,0x94,0x20
#   -> 原始字节 [23,35,68,17,12,44,9,88,74,16]
# 0x4d5160: substring(0,6)  0x3025ac: base64 decode  0x5fcdf4: UTF-8 encode
# 0x30279c: XXTEA(delta 0x9E3779B9)
#
# 注意：地址随构建/x86_64+arm64 双库而变，务必按字符串 xref 重新定位，不要写死。
#       常量也可能随版本变化，必须从本目标 APK 里取。

# ------------------------------------------------------------------

# 2) solve.py —— 离线解密（XXTEA + includeLength）
import base64, struct, json

DELTA = 0x9E3779B9
raw = open('index04.raw.bin', 'rb').read()
s = raw.decode('latin1')
consts = bytes([23, 35, 68, 17, 12, 44, 9, 88, 74, 16])

def to_u32(data):
    n = len(data) // 4 + (1 if len(data) % 4 else 0)
    v = [0] * n
    for i, b in enumerate(data):
        v[i >> 2] |= b << ((i & 3) * 8)
    return v

def fix_key(kb):
    kb = bytearray(kb)
    return bytes(kb[:16]) if len(kb) >= 16 else bytes(kb + b'\x00' * (16 - len(kb)))

def dec(v, k):
    n = len(v) - 1
    y = v[0]
    q = 6 + 52 // n
    sm = (q * DELTA) & 0xFFFFFFFF
    while sm:
        e = (sm >> 2) & 3
        for p in range(n, 0, -1):
            z = v[p - 1]
            mx = ((((z >> 5) ^ ((y << 2) & 0xFFFFFFFF))
                   + ((y >> 3) ^ ((z << 4) & 0xFFFFFFFF))) & 0xFFFFFFFF) ^ \
                 ((((sm ^ y) & 0xFFFFFFFF) + ((k[(p & 3) ^ e] ^ z) & 0xFFFFFFFF)) & 0xFFFFFFFF)
            v[p] = (v[p] - mx) & 0xFFFFFFFF
            y = v[p]
        z = v[n]
        mx = ((((z >> 5) ^ ((y << 2) & 0xFFFFFFFF))
               + ((y >> 3) ^ ((z << 4) & 0xFFFFFFFF))) & 0xFFFFFFFF) ^ \
             ((((sm ^ y) & 0xFFFFFFFF) + ((k[(0 & 3) ^ e] ^ z) & 0xFFFFFFFF)) & 0xFFFFFFFF)
        v[0] = (v[0] - mx) & 0xFFFFFFFF
        y = v[0]
        sm = (sm - DELTA) & 0xFFFFFFFF
    return v

key = fix_key(s[:6].encode('latin1') + consts)          # 密文前 6 字符 + 10 常量 = 16B key
c = base64.b64decode(s[6:] + '=' * ((4 - (len(s) - 6) % 4) % 4))   # 第 7 字符起才是密文
v = to_u32(c)
d = dec(list(v), to_u32(key))
ln = d[-1]                                                # includeLength: 末 word = 明文长度
out = b''.join(struct.pack('<I', w) for w in d[:-1])[:ln]
open('index04.plain.txt', 'wb').write(out)
print("cipher bytes", len(c), "plain len", len(out))
print(out[:600].decode('utf-8', 'replace'))

# 实测输出（通道 B）：cipher bytes 12528  plain len 12524
# 实测输出（通道 A，long11.oss163go.com / head6=67de91）：plain len 12676
# {"apiurls":["[\"http://<IP>\",\"http://<IP>\",...
# 顶层键：apiurls / apiurlsv2 / crashurls / kf2urls / kfurls / mqtturls / ossurls / uploadurls / verdate

# 3) 盘点（只读，不要请求这些主机）
python3 - <<'PY'
import json, urllib.parse
d = json.load(open('index04.plain.txt'))
print({k: (len(v) if isinstance(v, list) else type(v).__name__) for k, v in d.items()})
hosts = set()
for k in ('apiurls','apiurlsv2','uploadurls','crashurls','kfurls','kf2urls','mqtturls','ossurls'):
    for item in d.get(k) or []:
        u = item if isinstance(item, str) else str(item)
        h = urllib.parse.urlsplit(u if '://' in u else 'http://' + u).hostname
        if h: hosts.add(h)
print('unique hosts:', len(hosts))
PY
# task#38 实测：apiurlsv2 44 条、uploadurls 首条 http://nocfimg3401.g88888o.com/api/d1b443c9139up7a44、
#   crashurls https://tgrp.vista1092.com/report?appid=gogo、verdate 1794979318884、去重后 141 个主机

# 4) 用法
#   # 通道 A：curl 拉公网镜像 -> index04.raw.bin
#   # 通道 B：unzip -p target.apk assets/flutter_assets/assets/data/index04.html > index04.raw.bin
#   python3 disasm.py 0x4d511c 0x4d5188 0x3025ac 0x30279c   # 仅用于取常量，换版本要重找
#   python3 solve.py