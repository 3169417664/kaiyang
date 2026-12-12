#!/usr/bin/env bash
# cf_noext_route_oracle.sh
#
# 判定 Cloudflare managed challenge 是否对「候选 host 的无扩展名任意路径」失效，
# 并顺带跑路由词表拿「路径是否存在」的布尔 oracle。
#
# 用法:
#   ./cf_noext_route_oracle.sh <candidate-host> [control-host] [wordlist.txt]
#   例: ./cf_noext_route_oracle.sh clicks.example.io go.example.io routes.txt
#   环境变量: DELAY=3（每发间隔秒，默认 3）
#
# 前置:
#   1) 目标 host 前置 Cloudflare；
#   2) 有一台同 zone、当次仍被 challenge 拦住的对照 host（关键，缺了结论不可用）；
#   3) 全程直连（--noproxy '*'），带真实浏览器 UA。
#
# 判据（四步，缺一不可）:
#   1 对照基线: GET https://<control>/<random-noext>  -> 403 + Cf-Mitigated: challenge + 无 x-request-id
#   2 候选基线: GET https://<candidate>/<同一 random> -> 404/9B "Not Found" + x-request-id
#                                                      + cf-cache-status: DYNAMIC + 无 Cf-Mitigated
#   3 稳定性  : 3 个随机名 -> status+len+body sha256 前 12 位一致，x-request-id 逐发自异
#   4 信道有效: / /login /signup 等真路径出现 3xx/200 或不同长度（证明读到真实应用）
#   1+2+3+4 全满足 => challenge 对该 host 的无扩展名路径失效，oracle 成立。
#
# 失败常见原因:
#   - 走了代理（漏 --noproxy '*'）：出口 IP/UA 判定变化，且 mitm 可能改写 header/body，对照不可比
#   - 没带浏览器 UA：默认 curl UA 会被边缘直接 challenge，看起来"处处被拦"
#   - 路径带点（.css/.js/.ico/.json）：命中的是静态资源白名单旁路，属另一机制，会污染判据
#   - 对照 host 不在同 zone 或当时未被 challenge：只能证明"CF 没拦我"，不能证明该 host 规则失效
#   - 只发一次：边缘规则可能按阈值触发，单发不足以下结论
#   - 把 403 "Attention Required!"（无 cf-mitigated、无 x-request-id）当成 challenge：那是路径名类 WAF block
#   - 源站 catch-all 把所有不存在路径也回 200 SPA 外壳：oracle 失效，需另找能确定"不存在"的基线形态
#
# 影响: 仅泄露"某路径在源站是否存在"，不产出数据/凭据/功能；需遍历后按实际暴露面重新定级。
# ---------------------------------------------------------------------------
# 实测结果（已验证实例，2026-11-09，ARTEX 执行机 curl 8.18.0 --http1.1 --noproxy '*' + Chrome/131 UA，97 发，间隔>=3s）
#   CAND=clicks.<zone>  CTRL=go.<zone>（同 zone）
#   CTRL   /zzqqbogus7 -> 403|5617|...|challenge|-|-|-              <= 对照确实被 challenge
#   BOGUS  /zzqqbogus7 -> 404|9|0019dfc4b32d|-|<x-request-id>|DYNAMIC|-   <= 免质询直达源站
#   BOGUS2/BOGUS3      -> 404|9|0019dfc4b32d 同形（3/3 复现，x-request-id 逐发自异）
#   REAL   /           -> 302|86 |...|-|<x-request-id>|DYNAMIC|https://<main-site>
#   REAL   /login      -> 302|114|...|-|<x-request-id>|DYNAMIC|https://<affiliate>/affiliate/login/?
#   REAL   /signup     -> 302|117|...|-|<x-request-id>|DYNAMIC|https://<affiliate>/affiliate/register/?
#   59 名后台/运营/资金语义路径普查：仅 / /login /signup 三条真路由，其余 56 名全部与 bogus 逐字节同形
#   边界：/LOGIN -> 404/9B（大小写敏感，无 case-fold 假阳性）；/login/ -> 302 与 /login 同 Location
#   边界：GET /graphiql -> 403/5660B <title>Attention Required! | Cloudflare</title>、无 x-request-id、
#         无 cf-mitigated => 仍受 CF「路径名类 WAF block」约束，免质询 != 全放行
#   边界：POST /admin 与 POST /<bogus> 均 404/9B 带 x-request-id（Rack catch-all，无 CSRF 门）
#         => 该 host 是独立部署实例，不是同 zone 里另一套应用
#   边界：robots.txt / favicon.ico 字节数可与同 zone 其它实例比对，判断是否同一套部署
#
# 定级口径（本例 low）:
#   仅拿到「某路径在源站是否存在」的布尔 oracle，未读到业务数据/凭据/后台功能；
#   与「追加静态扩展名跳过 challenge」是不同机制：本条无需任何后缀，更强，且可能只在个别 host 成立
#   （同 zone 其它 host 同路径仍被 challenge）。
#   若后续在此信道上找到真正的未授权后台/资金接口，应按实际能力重新定级。
# ---------------------------------------------------------------------------
set -u
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'
CAND=${1:?usage: $0 <candidate-host> [control-host] [wordlist]}
CTRL=${2:-}
WL=${3:-}
DELAY=${DELAY:-3}
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT

# 输出: code|len|sha12|cfmit|x-request-id|cf-cache-status|location
probe() {
  local h=$1 p=$2 b hd meta cfmit reqid cc loc sha
  b="$TMP/body"; hd="$TMP/hdr"; : > "$b"; : > "$hd"
  meta=$(curl -sk --http1.1 --noproxy '*' -A "$UA" -m 25 \
           -D "$hd" -o "$b" -w '%{http_code}|%{size_download}' \
           "https://$h$p" 2>/dev/null) || meta='000|0'
  cfmit=$(tr -d '\r' < "$hd" | awk 'tolower($1)=="cf-mitigated:"{print $2; exit}')
  reqid=$(tr -d '\r' < "$hd" | awk 'tolower($1)=="x-request-id:"{print $2; exit}')
  cc=$(tr -d '\r'    < "$hd" | awk 'tolower($1)=="cf-cache-status:"{print $2; exit}')
  loc=$(tr -d '\r'   < "$hd" | awk 'tolower($1)=="location:"{print $2; exit}')
  sha=$(sha256sum "$b" | cut -c1-12)
  echo "${meta}|${sha}|${cfmit:--}|${reqid:--}|${cc:--}|${loc:--}"
}

PROBE_ID=$(openssl rand -hex 4 2>/dev/null || echo "fb$(date +%s)")

echo "== [1] control baseline (must be challenge) =="
if [ -n "$CTRL" ]; then
  R_CTRL=$(probe "$CTRL" "/zzqq$PROBE_ID")
  echo "CTRL   /zzqq$PROBE_ID ->  $R_CTRL"
  case "$R_CTRL" in
    *'|challenge|'*) echo "  [ok] 对照 host 确被 managed challenge 拦住";;
    *) echo "  [!!] 对照无效（未见 Cf-Mitigated: challenge）——本轮结论不可用，先查对照 host/代理/UA";;
  esac
  sleep "$DELAY"
else
  echo "(未提供对照 host：无法区分「CF 未开启」与「该 host 规则失效」，本轮结论不可用)"
fi

echo "== [2] candidate baseline =="
B1=$(probe "$CAND" "/zzqq$PROBE_ID"); echo "BOGUS  /zzqq$PROBE_ID ->  $B1"; sleep "$DELAY"
B2=$(probe "$CAND" "/zzqq$(openssl rand -hex 4 2>/dev/null || echo r2$RANDOM)"); echo "BOGUS2 ->  $B2"; sleep "$DELAY"
B3=$(probe "$CAND" "/zzqq$(openssl rand -hex 4 2>/dev/null || echo r3$RANDOM)"); echo "BOGUS3 ->  $B3"; sleep "$DELAY"

BASE_SIG=$(echo "$B1" | cut -d'|' -f1-3)   # code|len|sha12
echo "  baseline sig = $BASE_SIG (code|len|sha12)"
case "$B1" in
  *'|challenge|'*) echo "  [x] 候选 host 也被 challenge：本旁路不成立";;
  *) echo "  [i] 候选 host 未见 cf-mitigated，继续看是否带源站特征头（x-request-id / cf-cache-status）";;
esac
for s in "$B2" "$B3"; do
  [ "$(echo "$s" | cut -d'|' -f1-3)" = "$BASE_SIG" ] || echo "  [!!] baseline 不一致，先调查再继续: $s"
done

echo "== [3] known real routes (信道有效性) =="
for p in / /login /signup; do
  r=$(probe "$CAND" "$p")
  if [ "$(echo "$r" | cut -d'|' -f1-3)" = "$BASE_SIG" ]; then tag=MISS; else tag=DIFF; fi
  printf '%-4s %-20s %s\n' "$tag" "$p" "$r"
  sleep "$DELAY"
done

echo "== [4] wordlist: DIFF=真路由/异常, MISS=与 bogus 逐字节同形 =="
if [ -n "$WL" ]; then
  while IFS= read -r name; do
    [ -z "$name" ] && continue
    case "$name" in \#*) continue;; esac
    p="/${name#/}"
    r=$(probe "$CAND" "$p")
    if [ "$(echo "$r" | cut -d'|' -f1-3)" = "$BASE_SIG" ]; then tag=MISS; else tag=DIFF; fi
    printf '%-4s %-40s %s\n' "$tag" "$p" "$r"
    sleep "$DELAY"
  done < "$WL"
else
  echo "(未给词表；可传第三个参数，每行一个路径，不带前导 /)"
fi
echo "== done =="