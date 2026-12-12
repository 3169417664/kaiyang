#!/usr/bin/env python3
# 见 /opt/artex/data/tasks/11/i21958/decrypt_pubkey.py
# 核心：CryptoJS 宽容 base64 解析 + PSK+seed 的 DES/AES 分支
MAP = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/="
REV = {c: i for i, c in enumerate(MAP)}

def cryptojs_b64_parse(s):
    s = ''.join(ch for ch in s if not ch.isspace())
    length = len(s); idx = s.find('=')
    if idx != -1: length = idx
    words = [0] * ((length * 6 + 31) // 32 + 2); nbytes = 0
    for i in range(length):
        if i % 4:
            b1 = REV.get(s[i - 1], 0) << ((i % 4) * 2)
            b2 = REV.get(s[i], 0) >> (6 - (i % 4) * 2)
            comb = (b1 | b2) & 0xFFFFFFFF
            w = nbytes >> 2; shift = (3 - (nbytes % 4)) * 8
            words[w] = (words[w] | ((comb << shift) & 0xFFFFFFFF)) & 0xFFFFFFFF
            nbytes += 1
    return b''.join(int(w).to_bytes(4, 'big') for w in words)[:nbytes]

PSK_B64 = {'PC': 'dCY@Yg==', 'MOBILE': 'dGJAJg==', 'H5': 'dEBiJg=='}   # -> t&\0b / tb@& / t@b&
AIV_B64 = {'PC': 'MWE2ZDZiYzEtMTQyZi00NA==', 'MOBILE': 'MmExZDhiYzAtMTQyZi00Nw==', 'H5': 'MTNhNGQ5YmMtMDQyZi00eA=='}
DIV_B64 = {'PC': 'MWE2ZDZiYzE=', 'MOBILE': 'MmExZDhiYzA=', 'H5': 'MTNhNGQ5YmM='}
PSK = {k: cryptojs_b64_parse(v).decode('utf-8', 'replace') for k, v in PSK_B64.items()}
AIV = {k: cryptojs_b64_parse(v).decode() for k, v in AIV_B64.items()}
DIV = {k: cryptojs_b64_parse(v).decode() for k, v in DIV_B64.items()}

def decrypt(d):
    plat = d.get('platform') or 'MOBILE'; seed = d.get('seed') or ''
    ct = cryptojs_b64_parse(d['publicKey']); key = (PSK[plat] + seed).encode()
    if str(d.get('encAlgVersion')) == '1':
        k16 = key[:16].ljust(16, b'\0'); iv = AIV[plat].ljust(16, '0').encode()[:16]
        dec = Cipher(algorithms.AES(k16), modes.CBC(iv)).decryptor(); pad = 128
    else:
        k8 = key[:8].ljust(8, b'\0'); iv = DIV[plat].ljust(16, '0').encode()[:8]
        dec = Cipher(algorithms.TripleDES(k8), modes.CBC(iv)).decryptor(); pad = 64  # 8B key == single DES
    pt = dec.update(ct) + dec.finalize(); u = sp.PKCS7(pad).unpadder()
    return (u.update(pt) + u.finalize()).decode()
