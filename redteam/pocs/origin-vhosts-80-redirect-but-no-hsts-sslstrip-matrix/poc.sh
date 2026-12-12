#!/usr/bin/env bash
# =============================================================================
# 源站「80 主动跳 443 + 全 vhost 零 HSTS」= 可被 SSL-strip 的降级链 —— 判定与复现
#
# 适用面：任何"明文口只做跳转、TLS 口不强制 HSTS"的部署。
#         这是 SSL-strip 能成立的**完整前提**：跳转是唯一升级机制，而浏览器不被要求记住它。
#
# 与相邻判据的分界（别混判）：
#   - 80 直接 200 给业务内容  → 更强的"明文平行入口"，另行定级（危害更高，无需 MITM 位）
#   - 应用层 307/302 的 Location 被写成 http:// 绝对地址 → 是应用/反代推断 scheme 的 bug，
#     单路由触发，属另一类条目的判据
#   - 本条：80 全部跳转（无业务面）+ 443 全部无 HSTS
#
# 前置条件：
#   1) 能直连源站 IP。前置 CDN/WAF 时必须先拿到真实源站（边缘节点上的 HSTS 配置
#      不代表源站，反之亦然）。本判定在 CDN 边缘上做没有意义。
#   2) curl 一律加 --noproxy '*'（走本机/平台 mitm 代理会改写响应头 = 假阴性）；
#      内部 CA / 自签场景加 -k。
#   3) 只读 GET/HEAD，串行、限速（本脚本每 Host 约 6 发）。
#
# 判据（三条必须同时成立，任一条不成立即证伪）：
#   A) :80 对 <每个 vhost> × <每个探测路径> 都返回 301/308，Location 指向
#      https://<同一 Host><同一 path>；无任何路径直接 200 业务内容
#   B) :443 对 <每个 vhost> 的响应头中，Strict-Transport-Security **完全不存在**
#      （出现 max-age>0 即证伪；max-age=0 等同撤销，注意区分）
#   C) :80 响应头无 Set-Cookie（有 → 存在明文会话 cookie，危害从 low 上调）
#
# 额外一发（判 catch-all）：用一个随机/伪造 Host 打 :80。
#   若同样 301/308 且 Location = https://<那个假 Host>/ —— 说明 80 面没有"按 vhost
#   白名单保留的明文路径"（如 ACME 校验、健康检查）可被寄望，降级面覆盖整机。
#
# 危害定级参考：
#   A+B 成立、80 仅跳转、无明文 Cookie            → low（需 MITM 位，且要主动剥离跳转）
#   A+B 成立、但 80 下发 Set-Cookie 或回显凭据     → medium/high
#   443 上还有 CSP 也不救场：CSP 不阻止协议降级，只能算"降级后仍有 XSS 兜底"。
#
# 证伪 / 常见假阴性：
#   - 只测 "/" 就下结论：nginx 侧可能只给部分 vhost 配了 301，必须逐 vhost 逐路径
#   - 用 HEAD(-I) 代替 GET：部分前置对 HEAD 有特殊处理，统一用 GET + -D - -o /dev/null
#   - 走代理 / 走了 CDN 边缘：看到的是边缘的头，不是源站的
#   - grep 用 'hsts' 这类模糊词易漏/易误命中，直接 grep '^strict-transport-security'
#   - 域名在主域 HSTS preload 名单里（如已提交 preload）时窗口实际关闭，
#     需另查 preload 状态后才可判定"可降级"
#   - 浏览器首次访问无 preload 记录时，http:// 是第一跳——这正是可利用窗口
# =============================================================================

set -u

if [ $# -lt 2 ]; then
  echo "usage: bash $0 <ORIGIN_IP> <vhost1> [vhost2 ...]" >&2
  exit 2
fi

IP="$1"; shift
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'
PATHS='/.well-known/acme-challenge/ /robots.txt /'

echo "### target origin: $IP"
echo

for H in "$@"; do
  echo "==================== vhost: $H ===================="

  # --- A) 明文口是否为纯跳转 ---------------------------------------------
  echo "[A1] :80 GET / (以 Host 指定 vhost)"
  curl -sS --noproxy '*' -m 15 -A "$UA" -D - -o /dev/null \
       -H "Host: $H" "http://$IP/" 2>&1 | sed -n '1,10p'

  echo "[A2] :80 保留明文路径探测（任何 200 业务内容都会改变定级）"
  for P in $PATHS; do
    printf '  %-34s ' "$P"
    curl -sS --noproxy '*' -m 15 -A "$UA" -o /dev/null -w 'code=%{http_code} size=%{size_download}\n' \
         -H "Host: $H" "http://$IP$P" 2>&1
  done

  echo "[A3] :80 是否下发 Set-Cookie（判据 C）"
  curl -sS --noproxy '*' -m 15 -A "$UA" -D - -o /dev/null \
       -H "Host: $H" "http://$IP/" 2>&1 \
    | grep -i '^set-cookie' || echo '  (none)'

  # --- B) TLS 口是否下发 HSTS -------------------------------------------
  echo "[B]  :443 响应头（--resolve 钉源站，保留 SNI）关键行"
  curl -skS --noproxy '*' -m 15 -A "$UA" -D - -o /dev/null \
       --resolve "$H:443:$IP" "https://$H/" 2>&1 \
    | sed -n '1,14p'
  HSTS=$(curl -skS --noproxy '*' -m 15 -A "$UA" -D - -o /dev/null \
              --resolve "$H:443:$IP" "https://$H/" 2>/dev/null \
         | grep -i '^strict-transport-security' || true)
  if [ -z "$HSTS" ]; then
    echo "  >>> HSTS: ABSENT  (判据 B 成立)"
  else
    echo "  >>> HSTS: $HSTS  (判据 B 不成立 → 本条证伪)"
  fi
  echo
done

# --- 额外：catch-all 探测（判断 80 面有无按 Host 保留的明文例外）-----------
FAKE="probe-$(date +%s).invalid"
echo "==================== catch-all 探测: Host: $FAKE ===================="
curl -sS --noproxy '*' -m 15 -A "$UA" -D - -o /dev/null \
     -H "Host: $FAKE" "http://$IP/" 2>&1 | sed -n '1,10p'
echo
echo "# 若这里也 301/308 到 https://$FAKE/ → 明文面无 Host 白名单例外，降级覆盖整机"
echo "# 若这里 200 出默认站/业务内容 → 说明 80 面存在明文业务，按『明文平行入口』另行评估"