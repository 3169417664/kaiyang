# 前端静态 chunk 硬编码 RSA 私钥：提取 + 离线验活

## 0. 背景（本条实测形态）
- 目标形态：Next.js 前端，静态资源独立 CDN（本例 static.<brand>.com/prd/<assetset>/<build>/_next/static/chunks/*.js），匿名可下载。
- 命中点：某个 chunk（约 2,938,583B）内嵌一对 PEM：
  - `-----BEGIN PUBLIC KEY-----`  → 用于 `KEYUTIL.getKey()` + `KJUR.crypto.Cipher.encrypt(encodeURI(v), key, "RSA")`
  - `-----BEGIN RSA PRIVATE KEY-----` → 用于 `KEYUTIL.getKey()` + `decodeURI(Cipher.decrypt(v))`
- 唯一调用点：`isApp()` 判真后的隐藏调试入口 `appEasterEgg`，解密结果被直接写入三个 cookie：`uc_token` / `u_id` / `ucenter-token`。
- 同一密钥块在另外两个 chunk 里重复出现 → 说明是构建产物里的常量，不是动态下发。

## 1. 定位 chunk
```bash
curl -sS -A "$ARTEX_UA" https://<TARGET>/ -o index.html
grep -oE 'https?://[^"]+/_next/static/chunks/[A-Za-z0-9_.-]+\.js' index.html | sort -u
# 主包里的 chunk 映射表还能列出更多懒加载 chunk
for u in $(cat chunks.txt); do
  curl -sS -A "$ARTEX_UA" -o "$(basename "$u")" "$u"
done
```

## 2. 定位密钥（按字节偏移，避免被 minified 长度打败）
```bash
grep -abo 'BEGIN RSA PRIVATE KEY' *.js
grep -abo 'BEGIN PUBLIC KEY'      *.js
# 兼容字符串表/转义：也试
grep -abo 'MIIEpAIB' *.js
grep -abo 'MIIBIjANBgkq' *.js
```

## 3. 提取与验活脚本
```python
#!/usr/bin/env python3
# rsa_from_chunk.py <chunk.js>
import re, sys, base64, hashlib
from cryptography.hazmat.primitives import serialization

src = open(sys.argv[1], encoding='utf-8', errors='ignore').read()

def pem_blocks(tag):
    pat = r'-----BEGIN %s-----(.*?)-----END %s-----' % (tag, tag)
    out = []
    for body in re.findall(pat, src, re.S):
        b64 = ''.join(body.split())
        der = base64.b64decode(b64)
        out.append((der, b64))
    return out

def show(tag, der):
    print(tag, 'len', len(der), 'sha256', hashlib.sha256(der).hexdigest())

privs = pem_blocks('RSA PRIVATE KEY')
pubs  = pem_blocks('PUBLIC KEY')
print('private blocks:', len(privs), 'public blocks:', len(pubs))

privs_ok = []
for der, b64 in privs:
    show('priv', der)
    try:
        k = serialization.load_der_private_key(der, password=None)
        n = k.private_numbers().public_numbers.n
        print('  loaded: key_size=%d e=%d' % (k.key_size, k.private_numbers().public_numbers.e))
        print('  n_sha256', hashlib.sha256(n.to_bytes((n.bit_length()+7)//8, 'big')).hexdigest())
        privs_ok.append((k, n))
    except Exception as e:
        print('  load failed:', e)

for der, b64 in pubs:
    show('pub ', der)
    try:
        pk = serialization.load_der_public_key(der)
        n = pk.public_numbers().n
        print('  e=%d match_any_priv=%s' % (pk.public_numbers().e, any(n == pn for _, pn in privs_ok)))
    except Exception as e:
        print('  load failed:', e)

# 自证配对：包内公钥加密 → 包内私钥解密
from cryptography.hazmat.primitives.asymmetric import padding
from cryptography.hazmat.primitives import hashes
if privs_ok and pubs:
    k, n = privs_ok[0]
    tmp = b'ARTEX-RSA-PAIRING-PROBE'
    ct = k.public_key().encrypt(tmp, padding.PKCS1v15())
    print('roundtrip ok:', k.decrypt(ct, padding.PKCS1v15()) == tmp)
```

注意：真实密钥 PEM 不入库、不写进报告正文，只记录 der_sha256 / n_sha256 作为指纹。

## 4. 三方对照
- `der_sha256`：同一私钥在不同 chunk 里必须一致（本例三处重复，指纹相同）。
- `n_sha256`：私钥的 n 与包内公钥的 n 必须相等（本例比对 True，2048/65537）。
- 源码 sink 对照：确认 `decrypt(...)` 的下游是 cookie 写入还是请求签名。
  - 写 cookie（本例 uc_token/u_id/ucenter-token）→ 影响面取决于服务端是否采信前端写入值，需要 App 侧密文样本才能升级定级。
  - 参与请求签名（另一类常见形态）→ 可直接离线伪造 sign，服务端采信即高危。

## 5. 定级建议
- 只有「私钥随公开资源分发 + 可离线加载」= info-leak / low~medium。
- 加上「拿到真实密文可解出有效令牌」或「伪造签名被服务端接受」才能升 high/critical。
- 本例因此按 low 记录，作为 App token 分发链路的独立线索，不据此声称会话伪造。

## 6. 修复视角
私钥不应出现在任何前端构建产物中；App 调试入口应改为服务端挑战/短时一次性密钥，且调试入口在生产构建中彻底 tree-shake 掉。