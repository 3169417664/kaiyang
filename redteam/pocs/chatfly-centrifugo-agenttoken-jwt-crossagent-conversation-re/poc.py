# chat-fly 客服 Centrifugo WS：agentToken JWT → connect token → 跨坐席实时读会话
# 组件：apiv2.chat-fly.com（管理面）+ wss://ws.chat-fly.com/connection/websocket（Centrifugo OSS，Envoy 前置）
# 换目标只改 API_BASE / WS_URL。所有请求串行、最小化取证。

# ─────────────────────────────────────────────────────────────
# 0. 服务判型（零凭据）
# ─────────────────────────────────────────────────────────────
curl -sS --noproxy '*' -D- https://ws.chat-fly.com/health
#  200；响应头 x-envoy-decorator-operation: centrifugo-ws-service...svc.cluster.local:8000/*
curl -sS --noproxy '*' https://ws.chat-fly.com/admin/init
#  {"authenticated":false,"edition":"oss","insecure":false}
#  insecure:true 时 Centrifugo Admin UI 无口令，直接接管 WS 服务，优先级更高。
#  / 返回 Centrifugo admin web UI。

# ─────────────────────────────────────────────────────────────
# 1. 取 agentToken（需有效坐席票据 + 白名单出口 IP）
# ─────────────────────────────────────────────────────────────
export TOKEN='<坐席 admin-plus-token>'
export MYIP='<该坐席白名单出口公网 IP>'
curl -sS --noproxy '*' \
  -H "Authorization: Bearer $TOKEN" \
  -H "X-Forwarded-For: $MYIP" \
  -H 'Content-Type: application/json' -d '{}' \
  https://apiv2.chat-fly.com/v1/admin/agent/agent_info
# 200 → {
#   "code":0,
#   "data":{
#     "agentToken":"eyJhbGciOiJIUzI1NiIs...",           # HS256，30 分钟有效
#     "agentInfo":{"uid":"<AGENT_UID>","name":"<坐席名>"},
#     "enterpriseInfo":{"id":"<ENT_ID>","key":"<ENT_KEY>"} # 解密 payload 用
#   }
# 失败：401 = 票据失效；4000/4102 类 = XFF 不在白名单。
# 该 JWT 的 claims 已内含频道授权：agent_broadcast:<ENT_ID>、agent_group:<GID>×N、personal:#<AGENT_UID>。

# ─────────────────────────────────────────────────────────────
# 2. 连 WS：agentToken 原样作 Centrifugo connect token（无换取环节）
# ─────────────────────────────────────────────────────────────
# 原始帧（text）：
#   {"id":1,"connect":{"name":"js","version":"5.0.0","token":"<agentToken>"}}
# 预期回包：
#   {"id":1,"connect":{"client":"...","version":"0.0.0 OSS",
#     "subs":{"agent_broadcast:<ENT_ID>":{}, "agent_group:<GID1>":{}, ...,
#             "personal:#<AGENT_UID>":{}},
#     "ping":25,"pong":true}}
# 收到 subs 即成立：服务端按 JWT 自动订阅，无需再发 subscribe。
# 收到 ping 建议回 {"pong":{}}（不回也能持续收 push，但长连接会被回收）。
# 失败形态：close 1000 且无 connect 回包 = token 不被接受（UUID/空/随机/自签 alg=none/HS256 错钥都这样）。

# ─────────────────────────────────────────────────────────────
# 3. 被动采集 + 解密（ws_capture.py + dec.py）
# ─────────────────────────────────────────────────────────────
python3 ws_capture.py "$AGENT_TOKEN" 150
# 输出 DUR/pushed、各频道前缀计数、cmd 分布、PII 命中、样本。

# dec.py —— payload 格式：base64( iv[12] || AES-256-GCM 密文+tag )
cat > dec.py <<'EOF'
import base64, hashlib, sys
from cryptography.hazmat.primitives.ciphers.aead import AESGCM
EKEY = '<ENT_KEY>'
EID  = '<ENT_ID>'
MK = hashlib.md5((EKEY + '|' + EID).encode()).hexdigest().encode()
def dec(s):
    raw = base64.b64decode(s)
    return AESGCM(MK).decrypt(raw[:12], raw[12:], None).decode('utf-8', 'replace')
if __name__ == '__main__':
    print(dec(sys.argv[1]))
EOF

# ws_capture.py —— 最小可复用采集器
cat > ws_capture.py <<'EOF'
import os, sys, json, ssl, time, re, collections, websocket
from urllib.parse import urlparse
sys.path.insert(0, '.')
from dec import dec

# 可选：经代理（CONNECT）
P = os.environ.get('HTTPS_PROXY')
kw = {}
if P:
    u = urlparse(P)
    kw = dict(http_proxy_host=u.hostname, http_proxy_port=u.port,
              http_proxy_auth=(u.username, u.password or ''))

tok = sys.argv[1]
DUR = int(sys.argv[2]) if len(sys.argv) > 2 else 120
ws = websocket.WebSocket(sslopt={"cert_reqs": ssl.CERT_NONE})
ws.connect('wss://ws.chat-fly.com/connection/websocket', timeout=20,
           origin='https://ws.chat-fly.com', **kw)
ws.send(json.dumps({"id": 1, "connect": {"name": "js", "version": "5.0.0", "token": tok}}))
ws.settimeout(60)

def classify(txt):
    h = set()
    if re.search(r'(?<!\d)1[3-9]\d{9}(?!\d)', txt):        h.add('mobile11')
    if re.search(r'(?<!\d)\d{17}[\dXx](?!\d)', txt):       h.add('idcard18')
    if re.search(r'(?<!\d)\d{16,19}(?!\d)', txt):          h.add('card16_19')
    if re.search(r'0x[a-fA-F0-9]{40}', txt):               h.add('evm')
    if re.search(r'(密码|口令|交易密码|支付密码)[:：=\s]*\S{4,}', txt): h.add('plainpwd')
    return h

end = time.time() + DUR
stats, chans, pii, samples = collections.Counter(), collections.Counter(), collections.Counter(), []
n_raw = 0
while time.time() < end:
    try:
        m = ws.recv()
    except Exception as e:
        stats['recv_exc:' + type(e).__name__] += 1; break
    try:
        j = json.loads(m)
    except Exception:
        stats['unparsed'] += 1; continue
    if j.get('id') == 1: stats['connect'] += 1; continue
    if 'ping' in j: ws.send(json.dumps({"pong": {}})); continue
    p = j.get('push')
    if not p: stats['nonpush'] += 1; continue
    pub, ch = p['pub']['data'], p['channel']
    chans[ch.split(':')[0]] += 1
    n_raw += 1
    pt = dec(pub.get('payload', ''))
    try:
        tj = json.loads(pt)
    except Exception:
        stats['decrypt_fail'] += 1; continue
    stats[str(tj.get('cmd') or ('type%s' % tj.get('type')))] += 1
    h = classify(pt)
    for x in h: pii[x] += 1
    if (h or len(samples) < 6) and len(samples) < 40:
        samples.append({'ch': ch[:40], 'from': pub.get('from_uid'),
                        'hits': sorted(h), 'pt': pt[:300]})
json.dump({'stats': dict(stats), 'chans': dict(chans), 'pii': dict(pii),
           'samples': samples}, open('capture_out.json', 'w'), ensure_ascii=False)
print('DUR', DUR, 'pushed', n_raw)
print('chans', dict(chans)); print('stats', dict(stats)); print('PII', dict(pii))
for s in samples[:15]: print(json.dumps(s, ensure_ascii=False)[:400])
EOF

# ─────────────────────────────────────────────────────────────
# 4. 能力边界（证明只读、限声明频道）
# ─────────────────────────────────────────────────────────────
# {"id":14,"subscribe":{"channel":"conversation:<他人 conversation_id>"}}
#   → {"id":14,"error":{"code":103,"message":"permission denied"}}
# presence  → 108；publish → 102；history → 103
# 结论：仅能被动读 JWT 声明的 agent_broadcast / agent_group / personal 频道，不能任意会话订阅、不能写。

# ─────────────────────────────────────────────────────────────
# 判据汇总
# ─────────────────────────────────────────────────────────────
# ① /health 头出现 centrifugo-ws-service；② agent_info 200 且给出 agentToken；
# ③ connect 回包 subs 含 agent_broadcast + agent_group*N + personal；
# ④ 被动 N 分钟后从 conversation 频道解出他人会话明文（身份证/订单号/金额）；
# ⑤ 订阅其他 conversation:* 被 103 拒（说明越权来自 JWT 频道声明，而不是 WS 网关整体裸奔）。