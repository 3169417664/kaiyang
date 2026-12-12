# 公网 DNS 直出 RFC1918 → VPC 网段/内部服务 IP 泄露（多 env 通用探针）
# 目标示例（已脱敏为 <env>/<region>/<brand> 形式，替换即可）
#
# 生产集群 mt-prod（同 zone 公网 ELB 存在，但未路由这些 host）：
#   og-cms.<env>.<region>.<brand>.<tld>      -> 10.3.105.213 / 10.3.60.165 / 10.3.79.141
#   tiltrips.<env>.<region>.<brand>.<tld>    -> 同三 IP
#   risk-engine.<env>.<region>.<brand>.<tld> -> 同三 IP
#
# dev 集群（关键：internal. 前缀的内部主机名也照样在公网 zone 里配了私网 A 记录）
#   keycloak.internal.el-central-dev.<brand>.<tld> -> 10.112.64.198
#   api.internal.el-central-dev.<brand>.<tld>      -> 10.112.64.198      # el-central-dev VPC 10.112.0.0/16
#   keycloak.mt-dev.ue2.<brand>.<tld>              -> 10.65.46.160 / 10.65.119.194 / 10.65.72.20
#                                                                        # mt-dev.ue2 集群 10.65.0.0/16
#
# 注意 multi-A 服务（多副本 Keycloak 等）是轮询返回，重复解析几次才拿全 IP。

#!/usr/bin/env bash
set -u

# 生产集群
HOSTS_PROD=(
  "og-cms.mt-prod.ue2.monkeytilt.pro"
  "tiltrips.mt-prod.ue2.monkeytilt.pro"
  "risk-engine.mt-prod.ue2.monkeytilt.pro"
)
WILDCARD_PROD="zzz-probe-wildcard.mt-prod.monkeytilt.pro"  # 泛解析阴性对照，改成本 zone 下随机标签
ELB_PROD="3.128.242.147"                                   # 同 zone 公网 ELB，仅用于可达性对照

# dev 集群（el-central-dev 用 internal. 前缀）
HOSTS_DEV=(
  "keycloak.internal.el-central-dev.monkeytilt.pro"
  "api.internal.el-central-dev.monkeytilt.pro"
  "keycloak.mt-dev.ue2.monkeytilt.pro"
)
WILDCARD_DEV="zzzrandom98765.mt-dev.ue2.monkeytilt.pro"    # dev zone 泛解析阴性对照

resolve_all () {   # $1=resolver(base url)  $2..=hosts
  local base="$1"; shift
  for h in "$@"; do
    echo "--- $h"
    curl -s --noproxy '*' "https://${base}?name=${h}&type=A" | python3 -c '
import sys,json
d=json.load(sys.stdin)
print("Status=%s" % d.get("Status"))
for a in d.get("Answer",[]) or []:
    print("  type=%s data=%s" % (a.get("type"), a.get("data")))
'
  done
}

echo "== 1) Cloudflare DoH (application/dns-json) =="
echo "## prod"
resolve_all "cloudflare-dns.com/dns-query" "${HOSTS_PROD[@]}" "$WILDCARD_PROD"
echo "## dev"
resolve_all "cloudflare-dns.com/dns-query" "${HOSTS_DEV[@]}" "$WILDCARD_DEV"

echo "== 2) Google DoH (交叉验证) =="
echo "## prod"
resolve_all "dns.google/resolve" "${HOSTS_PROD[@]}" "$WILDCARD_PROD"
echo "## dev"
resolve_all "dns.google/resolve" "${HOSTS_DEV[@]}" "$WILDCARD_DEV"

echo "== 3) 可达性对照：把 host 强指到同 zone 公网 ELB，看是否有 server 块 =="
for h in "${HOSTS_PROD[@]}"; do
  code=$(curl -sk --noproxy '*' -o /dev/null -w '%{http_code} %{size_download}' \
    --resolve "${h}:443:${ELB_PROD}" "https://${h}/")
  echo "$h -> $code   # 404 + 小体积 nginx 默认页 = 公网 ELB 未路由该 host（仅 DNS 泄露）"
done
# dev 集群通常没有对应公网 ELB，跳过；若能从同 zone 公网入口 --resolve 过去且返回业务页，
# 则性质升级为「绕过边界直连内部服务」，应另立 finding。

# ---- 判据 ----
# 命中：两家 DoH 都返回 Status=0，Answer 里 type=1 的 data 落在 RFC1918（10/8、172.16/12、192.168/16）
#       且随机子域对照为 Status=3 (NXDOMAIN)  -> 显式私网 A 记录，泄露 VPC 网段 + 服务清单
# 不成立：随机子域也返回同样私网 IP   -> 泛解析，结论降级为"仅网段泄露"
#        两家解析器结果不一致         -> 先排除 DNS 劫持/缓存，再下结论
# 升级：--resolve 对照返回 200 业务页 -> 不只是泄露，已可绕过边界直连内部服务

# ---- 产出怎么用 ----
# · 记录 网段/服务名/IP 三元组，作为 SSRF、内网 pivot、DNS rebinding 的精确坐标
#   （典型后续：经站上 SSRF 直打 keycloak.internal.*:8080/... 或 Prometheus/Kafka UI）
# · 同 zone 其它公网 host 的解析结果可与私网清单比对，推断哪些服务只在内网暴露
# · 多 env 都要扫：生产不泄露不代表 dev 不泄露（本例 dev 泄露了两个更完整的网段）
# · 不要把"DNS 返回了私网 IP"写成"可以访问该内网服务"——必须附可达性对照结果
