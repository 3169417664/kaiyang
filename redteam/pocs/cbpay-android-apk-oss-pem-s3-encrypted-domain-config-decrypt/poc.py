#!/usr/bin/env python3
# oss_dec.py —— 用 APK 里硬编码的 oss.pem 解密 S3 分发的加密域名配置
# 依赖: pip install pycryptodome
# 用法: python3 oss_dec.py <oss.pem> <index01.txt>

import sys, base64
from Crypto.PublicKey import RSA
from Crypto.Cipher import PKCS1_v1_5
from Crypto.Util.number import long_to_bytes

BLOCK = 256  # RSA-2048

def decrypt_blob(key, raw: bytes) -> bytes:
    """raw 可能是 base64 文本或二进制；可能是单块也可能是多块拼接"""
    try:
        txt = raw.decode('ascii').strip()
        if all(c in 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/=\r\n' for c in txt):
            data = base64.b64decode(txt)
        else:
            data = raw
    except UnicodeDecodeError:
        data = raw

    cipher = PKCS1_v1_5.new(key)
    if len(data) == BLOCK:
        out = cipher.decrypt(data, b'ERR')
        if out == b'ERR':
            raise SystemExit('[-] padding 校验失败：密钥不匹配或密文损坏')
        return out
    if len(data) % BLOCK == 0:
        chunks = []
        for i in range(0, len(data), BLOCK):
            part = cipher.decrypt(data[i:i + BLOCK], b'ERR')
            if part == b'ERR':
                raise SystemExit(f'[-] 第 {i // BLOCK} 块解密失败')
            chunks.append(part)
        return b''.join(chunks)
    raise SystemExit(f'[-] 密文长度 {len(data)} 不是 {BLOCK} 的整数倍')

def main():
    if len(sys.argv) != 3:
        raise SystemExit(__doc__ or 'usage: oss_dec.py <oss.pem> <index.txt>')
    key = RSA.import_key(open(sys.argv[1], 'rb').read())
    print(f'[*] key bits = {key.size_in_bits()}')
    raw = open(sys.argv[2], 'rb').read()
    print(f'[*] ciphertext raw = {len(raw)}B')
    plain = decrypt_blob(key, raw)
    print(f'[+] plaintext {len(plain)}B:')
    print(plain.decode('utf-8', 'replace'))
    # 判据: 输出应为逗号分隔的 URL / IP 列表，形如
    #   http://api-node1.example.com,http://api-node2.example.com
    # 或 http://IP1,http://IP2,https://kefu.example.com

if __name__ == '__main__':
    main()

# ---------------------------------------------------------------------------
# 取证/复现全流程（只读）
# ---------------------------------------------------------------------------
# 1) 下载页 -> 短链 -> APK
#   curl -sS http://<DOWNLOAD_HOST>/data.json
#   # {"IOS":["https://..."],"Android":["https://<short>/query/<token>"],"H5Url":"https://..."}
#   curl -sSI "https://<short>/query/<token>"        # 302 Location: https://<cdn>/xxxx.apk
#   curl -sS -o app.apk "https://<cdn>/xxxx.apk"
#
# 2) 包里翻密钥
#   unzip -l app.apk | grep -iE 'encrypt|\.pem'
#   unzip -o app.apk 'assets/flutter_assets/assets/encrypt/*' -d apk
#   # oss.pem(2048) / api_private.pem(1024) / api_public.pem(1024) / staging/ 同套
#
# 3) 找配置桶/键名
#   strings -a apk/lib/arm64-v8a/libapp.so | grep -iE 's3\.ap-east-1|index0[0-9]?\.txt' | sort -u
#
# 4) 解密
#   curl -sS "https://<bucket>.s3.ap-east-1.amazonaws.com/index01.txt" -o idx.txt
#   python3 oss_dec.py apk/assets/flutter_assets/assets/encrypt/oss.pem idx.txt
#
# 5) 验证解出的节点真实存活（阿里云 WAF 前置特征）
#   curl -sSD- "http://<解出的IP>/" -o /dev/null | grep -iE 'acw_tc|server'
#   # Set-Cookie: acw_tc=...  +  body "resource not found" => 真实 WAF 入口

# ---------------------------------------------------------------------------
# 同一 APK 内的第二套（1024-bit）密钥：移动网关请求/响应加解密
# ---------------------------------------------------------------------------
# api_private.pem / api_public.pem 为 RSA-1024 配对，用于 App <-> 移动网关的
# 请求体加密与响应体解密。持有私钥即可离线解开抓到的移动端密文报文，
# 并按同样信封伪造合法请求（配合 api_public.pem 加密）。
#
#   from Crypto.PublicKey import RSA
#   k = RSA.import_key(open('apk/assets/flutter_assets/assets/encrypt/api_private.pem','rb').read())
#   print(k.size_in_bits())   # 1024
#   # 抓包拿到的 base64 密文按 128 字节分块，PKCS1_v1_5 解密，流程同上（BLOCK=128）

# ---------------------------------------------------------------------------
# 影响面判定
# ---------------------------------------------------------------------------
# - 该配置文件是客户端的「域名引导链」，掌握它等于掌握客户端全部后端指向。
# - 若对应 S3 对象/桶 ACL 允许匿名 PUT（仅做 HEAD/GET 取证，不在未授权下试写），
#   则可写入自己加密的 index01.txt，使全量客户端指向攻击者域名 → 全量流量劫持。
# - 私钥静态固化在安装包中，换密钥需发版 + 服务端同时轮换，短期内无法止血。