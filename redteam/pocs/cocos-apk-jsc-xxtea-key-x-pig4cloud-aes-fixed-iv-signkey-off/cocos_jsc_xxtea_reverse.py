#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
cocos_jsc_xxtea_reverse.py —— Cocos Creator APK .jsc 离线还原 + 包内请求签名体系提取

用法:
    python3 cocos_jsc_xxtea_reverse.py <file.jsc> [key] [-o out.js]
    python3 cocos_jsc_xxtea_reverse.py assets_assets_main_index.80657.jsc x -o main.js
    python3 cocos_jsc_xxtea_reverse.py assets/ -r x        # 递归解整个 assets 目录

------------------------------------------------------------------
[1] 适用范围与前置
    Cocos Creator 2.x 打包的 Android 客户端，脚本以 assets/**/*.jsc 分发（XXTEA 密文），
    原生侧 lib/<abi>/libcocos.so（jsb）。前置=拿到 APK 能 unzip + python3。
    全程离线，不需要目标在线，不需要账号。产出=可读 JS + AES key/IV + signKey + Sign 算法。

[2] 原理
    .jsc = xxtea(gzip(js))：密文按 32 位小端 word 存放（通常 4 字节对齐），
    解密后最后一个 word = 原始明文长度；明文常为 gzip（magic 1f 8b），
    解压后形如 System.register("chunks:///_virtual/...")。
    key 的落点：Game::init 把常量写进 this+0x40（rodata 里极短字符串，本类目标为 "x"），
    BaseGame::init 经 vtable slot18(offset 0x90) 调 setXXTEAKey：
        6a07b8  mov  x1, x19
        6a07bc  ldr  x8, [x1], #0x40     ; x8 = this+0x40 处的 key 指针
        6a07c0  ldr  x8, [x8, #0x90]     ; vtable slot18
        6a07c8  blr  x8                  ; setXXTEAKey(...)
    key 被写进全局（本项目 @0x1bdb338），解密器从全局取。不是 JNI、不是网络下发，
    因此断网/改包都不影响，key 永远在包里。

[3] 提 key 的三条路（任一命中）
    a. strings -n 4 lib/arm64-v8a/libcocos.so | grep -nE 'XXTEA|setXXTEAKey'  # 只有符号名
    b. 反汇编 Game::init / BaseGame::init：找 ldr x8,[x1],#0x40 后接 ldr x8,[x8,#0x90]; blr x8，
       回溯 this+0x40 的写入点，通常是 adrp/add 指向 rodata 的极短常量。
    c. 兜底试弱 key：x / xxtea / cocos / 包名 —— 解出 gzip magic 即对。

[4] 明文 JS 里找什么（业务侧第二层）
    rg -a -o '.{0,110}(LOCAL_KEY|decrypt\\(t,r\\)|signKey|_staticToken|Sign=).{0,160}' main.js
    rg -a -o '5421698523412578' main.js                 # 固定 IV 是否跨包复用
    rg -a -o '[a-z0-9.-]+\\.oss-accelerate\\.aliyuncs\\.com' main.js
    rg -a -o '[a-z0-9.-]+\\.s3\\.ap-east-1\\.amazonaws\\.com' main.js
    rg -a -o '/cocos/config_data\\.json' main.js
    典型命中（值按脱敏规则从目标包现取，不落库）：
        t("LOCAL_KEY","<16 字节>")
        decrypt(t,r){r=Utf8.parse(r);var e=Utf8.parse("5421698523412578");...CBC,PKCS7}
        P.signKey = encrypt.decrypt("<base64 密文>", LOCAL_KEY)
        Sign = encrypt(S + Nonce, P.signKey)
        _staticToken.final = "<uuid>"
    另有内网日志上报地址（形态 http://10.x.x.x:5273/），属 recon 线索。

[5] 复算 signKey 与 Sign（固定 IV，pycryptodome）
    IV = b"5421698523412578"
    sign_key = unpad(AES.new(LOCAL_KEY, AES.MODE_CBC, IV).decrypt(b64decode(SIGNKEY_B64)), 16)
    sign     = b64encode(AES.new(sign_key, AES.MODE_CBC, IV).encrypt(pad(S+nonce, 16)))
    关键：LOCAL_KEY 必须按 Utf8.parse 的原始 16 字节当 key，
          不能当 CryptoJS passphrase（否则走 EVP_BytesToKey，padding error）。

[6] 判据
    正: 输出以 System.register("chunks:///_virtual 开头且体积 MB 级；
        明文里 LOCAL_KEY / 固定 IV / signKey 赋值 / Sign= 四处齐全，signKey 能解出 16 字节；
        交叉对账：包内 _staticToken.final 与 Web 侧匿名接口返回的 staticToken 一致（本目标成立）。
    负: 乱码/解压失败 = key 错或非 XXTEA；只有 key 没有 Sign 逻辑 = 仅「硬编码密钥泄露」。

[7] 常见失败原因
    乱码/末字离谱       -> key 错，或对 key 做了 KDF；Cocos 是原始字节直切 4 个 uint32
    末字 > 文件长度     -> 用大端读 / 未按 word 对齐；强制 <I 小端 + 4 字节补齐
    解密后不是 gzip     -> 明文本身没压缩或用了 lz4/zstd；先看 magic 再决定
    只解出一个 chunk    -> assets 下有多个 .jsc（分包），全量遍历，主 index 最大
    grep 不到 LOCAL_KEY -> 字符串表拆分/混淆；先做字符串数组还原
    signKey padding err -> key 用了 passphrase；必须 Utf8.parse 原始字节
    签名复算不一致      -> S 的拼接顺序/大小写/时间戳精度不对；回读 Sign=encrypt(<expr>) 的 expr 原文

[8] 影响边界（如实定级）
    本轮只做离线还原，未对线上发请求。可确证：客户端加密与请求签名材料完全暴露，
    等价于「客户端加密不构成安全边界」。signKey 派生成功后具备离线伪造 Sign 头的【能力】；
    服务端是否真的校验/采信，必须另做线上 A/B（合法 Sign vs 篡改 Sign 看 401/业务码）。
    没验活前写「潜在」，不要写「已绕过」。

[9] 交叉引用
    Web 侧同源暴露面（同一套 lobby/pig4cloud 模板，AES-128-ECB 'thanks,pig4cloud' 解预渲染快照）：
    同库 wg-hall-version-v2-prerender-snapshot-anon-config-leak。
    同一固定 IV 用于 HTTP 响应信封解密（token 派生 key）：同库 wg-lobby-pig4cloud-系-hall-chipher-信封。
    客户端 key 与 Web 侧 key 是两套不同密钥/算法，不要混用。
"""
import gzip
import os
import struct
import sys

DELTA = 0x9E3779B9
M = 0xFFFFFFFF


def key_words(key):
    """Cocos 的 key 按 4 个小端 uint32 取；不足 16 字节补 0。"""
    return list(struct.unpack("<4I", key.ljust(16, b"\x00")[:16]))


def _mx(z, y, s, k, p, e):
    a = ((z >> 5) ^ ((y << 2) & M)) & M
    b = ((y >> 3) ^ ((z << 4) & M)) & M
    c = ((s ^ y) + (k[(p & 3) ^ e] ^ z)) & M
    return ((a + b) & M) ^ c


def xxtea_decrypt_words(v, k):
    """标准 XXTEA 解密（原地）。v 为 uint32 列表。"""
    n = len(v) - 1
    if n < 1:
        return v
    y = v[0]
    q = 6 + 52 // (n + 1)
    s = (q * DELTA) & M
    while s:
        e = (s >> 2) & 3
        for p in range(n, 0, -1):
            z = v[p - 1]
            v[p] = (v[p] - _mx(z, y, s, k, p, e)) & M
            y = v[p]
        z = v[n]
        v[0] = (v[0] - _mx(z, y, s, k, 0, e)) & M
        y = v[0]
        s = (s - DELTA) & M
    return v


def decrypt_jsc(data, key):
    if len(data) % 4:
        data = data + b"\x00" * (4 - len(data) % 4)
    n = len(data) // 4
    v = list(struct.unpack("<%dI" % n, data))
    v = xxtea_decrypt_words(v, key_words(key))
    raw = struct.pack("<%dI" % n, *v)
    orig_len = v[-1]                       # 解密后的末字 = 原长（Cocos 约定）
    return raw[:orig_len] if 0 < orig_len <= len(raw) else raw


def maybe_gunzip(b):
    return gzip.decompress(b) if b[:2] == b"\x1f\x8b" else b


def dump_one(path, key, out=None):
    data = open(path, "rb").read()
    pt = decrypt_jsc(data, key)
    tag = "raw"
    if pt[:2] == b"\x1f\x8b":
        pt = gzip.decompress(pt)
        tag = "gzip"
    if out is None:
        out = os.path.splitext(os.path.basename(path))[0] + ".js"
    open(out, "wb").write(pt)
    print("[+] %s  %d -> %d bytes (%s, key=%r)" % (path, len(data), len(pt), tag, key))
    print("    head: %r" % pt[:48])
    print("    saved: %s" % out)
    return out


def main():
    args = [a for a in sys.argv[1:]]
    if not args:
        print(__doc__)
        sys.exit(1)
    key = b"x"
    out = None
    recursive = False
    pos = []
    i = 0
    while i < len(args):
        if args[i] == "-o":
            out = args[i + 1]; i += 2
        elif args[i] in ("-r", "--recursive"):
            recursive = True; i += 1
        else:
            pos.append(args[i]); i += 1
    if not pos:
        print("usage: cocos_jsc_xxtea_reverse.py <file.jsc|dir> [key] [-o out] [-r]")
        sys.exit(1)
    target = pos[0]
    if len(pos) > 1:
        key = pos[1].encode()

    if recursive and os.path.isdir(target):
        n = 0
        for root, _, files in os.walk(target):
            for f in files:
                if f.endswith(".jsc"):
                    p = os.path.join(root, f)
                    o = os.path.join(os.path.dirname(p), os.path.splitext(f)[0] + ".js")
                    try:
                        dump_one(p, key, o)
                        n += 1
                    except Exception as e:
                        print("[-] %s: %s: %s" % (p, type(e).__name__, e))
        print("[=] done, %d file(s)" % n)
        return
    dump_one(target, key, out)


if __name__ == "__main__":
    main()
