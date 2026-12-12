#!/usr/bin/env python3
# 用法: python decrypt_rsa_challenge.py rsa_private.pem "<base64_data>"
# 或:   python -c "import json,sys;print(json.load(open('resp.json'))['data'])" | xargs -I{} python decrypt_rsa_challenge.py rsa_private.pem {}
import sys, base64, binascii
from cryptography.hazmat.primitives import serialization
from cryptography.hazmat.primitives.asymmetric import padding

def load(pem_path):
    with open(pem_path, "rb") as f:
        return serialization.load_pem_private_key(f.read(), password=None)

def decrypt(key, b64):
    # JSEncrypt 默认 PKCS#1 v1.5 padding，输出按 UTF-8 解读
    raw = base64.b64decode(b64)
    return key.decrypt(raw, padding.PKCS1v15())

if __name__ == "__main__":
    if len(sys.argv) < 3:
        sys.exit("usage: decrypt_rsa_challenge.py <rsa_private.pem> <base64_data> [--raw]")
    key = load(sys.argv[1])
    pt = decrypt(key, sys.argv[2])
    print("key_size:", key.key_size, "bit")
    print("plain(hex):", pt.hex() if len(pt) == 16 else "-")
    try:
        print("plain:", pt.decode())
    except UnicodeDecodeError:
        print("plain(raw):", pt)

# ---- 原始 bundle 关键片段（模块 0xd4e，混淆但常量明文）----
# 0xd4e:function(b,d,f){f['d'](d,{'Im':...,'pe':...,'sT':function(){return k;}});
#   const h='MIGfMA0GCSqGSIb3DQEBAQUAA4GNADCBiQKBgQDYRtYL...'(1024bit 公钥),
#         j='-----BEGIN\x20RSA\x20PRIVATE\x20KEY-----\x0aMIIEowIBAAKCAQEAu8m0...'(2048bit 私钥);
#   async function k(q,s=j){const {JSEncrypt:u}=await f['e'](0xfede)...;
#        const v=new u(); v['setPrivateKey'](s); const w=v['decrypt'](q);
#        return !0x1===w?'':w;}                        // sT = 用私钥解服务端密文
#   async function m(q){const {JSEncrypt:s}=...; const u=new s(); u['setPublicKey'](h);
#        return u['encrypt'](q.toString());}           // 用公钥加密（请求方向）
#
# 调用方（同 bundle）：
#   b9 = await (0x0,U['sT'])(b5); return 0x4e23===b8 ? ab({'captchaId':b9,'result':!0x0}) : ...
#   bo = await (0x0,R['sT'])(bn); if(0x4e23===bm){ return am({'captchaId':bo,...}) }
#   // 0x4e23 = 20003 = 需人机校验
#
# 实测：POST /api/auth/v2/signup {} -> {"code":20003,"data":"RS4YvjmBeV0BHoKu..."}
#       decrypt -> b'3eb3e8b44eb91c0cac53dc2ba89f6bce'   (Geetest captchaId)