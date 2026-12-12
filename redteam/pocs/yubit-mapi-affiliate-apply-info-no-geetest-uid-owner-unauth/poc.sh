#!/usr/bin/env bash
# yubit 联盟申请提交接口 —— 匿名可达 + 不强制极验 + 不校验 uid 归属
# 入口: POST https://www.yubit.com/mapi/api/affiliate_api/public/apply-info
# 前置: 无凭据；Content-Type: application/json；请求间隔 >= 6s；建议经 EdgeOne 回源直连
#
# 用法: bash yubit_affiliate_apply_info.sh            # 跑三步判据
#       bash yubit_affiliate_apply_info.sh 1944410519 # 指定真实 uid 做第三步对照

set -u
H='www.yubit.com'
IP="${IP:-43.174.57.187}"      # 备选 43.159.106.108
REAL_UID="${1:-}"              # 可选：一个已知存在的 uid，用于第三步对照
BASE="https://$H/mapi/api/affiliate_api/public/apply-info"
EMAIL="ybt-probe-$(date +%s)@euploading.com"

req() {
  # $1 = body
  curl -sS --noproxy '*' -i --max-time 15 \
    -X POST "$BASE" \
    --resolve "$H:443:$IP" \
    -H "Host: $H" \
    -H 'Content-Type: application/json' \
    -H 'Connection: close' \
    -H 'User-Agent: Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36' \
    --data "$1"
}

echo '=== [0] 基线：空 body，预期 33200004 uid is required ==='
req '{}'
sleep 7

echo
echo '=== [1] 不存在的 uid + 不带任何 geetest 字段，预期 code:0 data:"ok" ==='
req "{\"uid\":9876543211,\"email\":\"$EMAIL\",\"communityName\":\"kbprobe\"}"
sleep 7

if [ -n "$REAL_UID" ]; then
  echo
  echo "=== [2] 真实 uid=$REAL_UID + 同 payload，响应应与 [1] 逐字节同形 ==="
  req "{\"uid\":$REAL_UID,\"email\":\"$EMAIL\"}"
  sleep 7
fi

echo
echo '=== 阴性对照 ==='
echo '-- GET 同 URL（应 404 len=0，仅 POST）'
curl -sS --noproxy '*' -i --max-time 15 "$BASE" \
  --resolve "$H:443:$IP" -H "Host: $H" -H 'Connection: close' | head -5
sleep 7
echo '-- body 用 apply_id/id 而非 uid（应仍回 33200004 uid required，说明无按 id/email 回读分支）'
req '{"apply_id":1,"id":1,"email":"probe@example.com"}'

# ------------------------------------------------------------------
# 判定
#   [0] code=33200004 "uid is required and must be positive"  -> handler 可达、只做 uid 必填
#   [1] code=0 data="ok"                                       -> 无凭据 + 无极验即可提交成功
#   [2] 与 [1] 响应同形（仅 time 字段不同）                     -> uid 存在性/归属均不校验
# 常见失败原因
#   * 26200006 "Too many visits" —— 网关限速，间隔提到 6s 以上或换出口 IP
#   * 401 —— Content-Type 不是 application/json（form 承载会走另一拦截器）
#   * 33200004 —— body 非法 JSON 或 uid 不是正整数
#   * 000 / TLS 错误 —— 本机挂代理需 --noproxy '*'；pod 不健康可换 EdgeOne 回源 IP
# ------------------------------------------------------------------