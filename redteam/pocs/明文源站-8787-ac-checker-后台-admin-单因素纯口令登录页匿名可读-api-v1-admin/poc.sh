# ac-checker / Nerver 后台：单因素口令登录页 + 401/404 路由存在性 oracle
#
# 前置条件
#   - 目标明文 HTTP 高位端口可直连（源站直出、绕开反代；无 Host 校验）
#   - 零账号 / 零 Cookie / 零 Authorization
#   - curl 必须 --noproxy '*'（走 mitm 代理会改写响应长度与文案 = 假阴性）
#   - 全部只读 GET，串行 >=1.1s；本方法不发送任何登录 POST、不做口令尝试
#
# ---------------------------------------------------------------------------
# 1) 基线：未文档化后台登录页（证明后台存在 + 取登录协议）
# ---------------------------------------------------------------------------
H=http://<HOST>:8787
curl -sS --noproxy '*' -D /tmp/admin.hdr -o /tmp/admin.html \
  -w '[%{http_code} %{size_download}B]\n' "$H/admin"

# 判据: 200 + 固定体积（本例 3111B）+ <title>Nerver - Admin Login</title>
#       正文仅一个 <input id="pw" type="password" placeholder="Admin password">
grep -oE '<title>[^<]*</title>|id="pw"[^>]*' /tmp/admin.html
# 页面内联脚本明文写出登录端点与请求体结构:
#   fetch("/api/v1/admin/login", {method:"POST",
#     headers:{"content-type":"application/json"},
#     body: JSON.stringify({password: pw})})
# ⇒ 单因素纯口令：无用户名字段、无验证码、无 TOTP
grep -oE '/api/v1/admin/login|\{password[^}]*\}' /tmp/admin.html
sleep 1.1

# ---------------------------------------------------------------------------
# 2) 阴性基线：随机 admin 子路径必须是 404「not found」
# ---------------------------------------------------------------------------
curl -sS --noproxy '*' -o /tmp/neg.body -w '[%{http_code} %{size_download}B]\n' \
  "$H/api/v1/admin/zzz-not-a-route-$RANDOM"
cat /tmp/neg.body; echo
# 判据: 404 + {"error":"not found","path":"..."}（path 原样回显）

# ---------------------------------------------------------------------------
# 3) 阳性基线：已知真实路由必须 401「未登录或会话已过期」
# ---------------------------------------------------------------------------
curl -sS --noproxy '*' -D /tmp/logs.hdr -o /tmp/logs.body \
  -w '[%{http_code} %{size_download}B]\n' "$H/api/v1/admin/logs"
cat /tmp/logs.body; echo
# 判据: 401 + {"ok":false,"error":"未登录或会话已过期"}（50B）

# 两条基线必须同时成立，且响应头同构（x-content-type-options / referrer-policy /
# x-frame-options / access-control-allow-origin / access-control-allow-methods），
# 仅状态码与文案分层 ⇒ 逐路由挂载，401/404 具有存在性判据价值。

# ---------------------------------------------------------------------------
# 4) 枚举后台功能面（只读、串行、每发 >=1.1s）
# ---------------------------------------------------------------------------
for p in logs config captures users orders channels stats settings tasks \
         accounts cards keys webhooks audit balances; do
  code=$(curl -sS --noproxy '*' -o /tmp/e.body -w '%{http_code}' "$H/api/v1/admin/$p")
  body=$(head -c 60 /tmp/e.body | tr '\n' ' ')
  echo "$p -> $code | $body"
  sleep 1.1
done
# 判读: 401 = 路由真实存在且进入会话校验；404 = 未挂载；
#       200 = 未挂鉴权（立刻按访问控制缺失上报，别再枚举口令）；
#       403 = 存在但被角色/来源门拦；405/Allow = 方法不匹配但路由存在。

# ---------------------------------------------------------------------------
# 5) 交叉验证：admin 命名空间不在公开蓝图内
# ---------------------------------------------------------------------------
curl -sS --noproxy '*' "$H/api/v1/docs" -o /tmp/docs.json -w '[%{http_code} %{size_download}B]\n'
python3 - <<'PY'
import json
d=json.load(open('/tmp/docs.json'))
eps=d.get('endpoints',[])
print('endpoints:',len(eps))
print('admin paths:',[e.get('path') for e in eps if 'admin' in str(e.get('path',''))])
PY
# 本例: 25 条端点 / 24 个唯一路径，无任何 admin 条目 ⇒ 后台面只能靠前端静态资源与路由枚举发现

# ===========================================================================
# 失败时的常见原因
#   · 经 mitm 代理取到 200 但长度为 0 / 文案漂移      ⇒ 先 --noproxy '*' 重放
#   · /admin 也 404                                    ⇒ 后台未部署或前缀改名（去前端 JS 找真实前缀）
#   · 随机 admin 子路径也 401                          ⇒ 前缀级统一鉴权，401/404 差分不存在
#   · 所有 admin 子路径全 404                          ⇒ 命名空间不同（试 /api/admin、/admin/api）
#   · 401 文案与全站其它业务 401 相同                  ⇒ 不能仅凭状态码判定，需结合 /docs 与 bundle 交叉
# ===========================================================================