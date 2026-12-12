#!/usr/bin/env bash
# 明文 HTTP（80）未强制 HTTPS / 未开 HSTS 判定 —— 以 New API 实例为例
# 用法: bash plaintext_http_check.sh <HOST> <ORIGIN_IP>
H="${1:?host}"; IP="${2:?origin ip}"
C="curl -s --noproxy '*' -m 12"

echo "== 1) 80 端口是否跳转 HTTPS（无 Location 直接 200 = 未强制）=="
$C -o /dev/null -D - "http://$H/api/status" | sed -n '1,8p'

echo "== 2) 裸 IP + Host 头：确认 80 反代的是同一业务实例（非停放页）=="
$C -H "Host: $H" "http://$IP/api/status" | head -c 400; echo

echo "== 3) 登录口令是否明文 JSON 提交（New API 专有字段）=="
$C "http://$H/api/status" | tr ',' '\n' | grep -E 'password_login_encryption_enabled|x-new|system_name'
# 判据: "password_login_encryption_enabled":false → 口令在 body 里明文，链路明文 = 抓包即得

echo "== 4) HSTS 是否下发（无 Strict-Transport-Security = 无法阻止降级）=="
curl -s --noproxy '*' -I -m 12 "https://$H" | grep -i -E 'strict-transport-security|location' || echo "(no HSTS header)"

echo "== 5) 明文登录接口对照（仅 1 次错误口令，用于证明服务端接受明文 body）=="
# 注意：只跑 1 次。New API 的 CriticalRateLimit 默认 20 次/20 分钟，超限会 429。
$C -X POST "http://$H/api/user/login" \
   -H 'Content-Type: application/json' \
   -d '{"username":"nonexistent_'"$RANDOM"'","password":"x"}' | head -c 300; echo

# ---- 后续利用面（拿到同路径流量后）----
# · tcpdump -i any -A 'tcp port 80 and host <HOST>' | grep -Ei 'password|token|Authorization'
#   一条命令即可从明文流里摘出 {"username":"..","password":".."} 与 Bearer sk-xxx。
# · 拿到帐号后打 /api/user/self、/api/token/ 取令牌，再评估额度与渠道；此步属后续横向，不在本条定级内。
# · 若同时命中 /api/status 的其他关闭项（register_enabled=false、setup 已初始化），说明口令是唯一入口，
#   明文链路的优先级上升：一次 MITM 就等于一次账号接管。