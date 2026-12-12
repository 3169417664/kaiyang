#!/usr/bin/env bash
# 公共 DNS 泄露 RFC1918 内网坐标 —— 被动验证脚本（只读，不向目标发包）
# 用法: bash dns-rfc1918-expose.sh <TARGET_DOMAIN> [候选子域前缀...]
# 例:   bash dns-rfc1918-expose.sh example.com gitlab jira opensearch jenkins harbor admin

DOMAIN="${1:-example.com}"; shift || true
PREFIXES=("$@")
if [ ${#PREFIXES[@]} -eq 0 ]; then
  PREFIXES=(gitlab git jenkins ci jira confluence wiki opensearch elastic kibana \
            grafana nexus harbor registry vault admin vpn jumpserver)
fi
RESOLVERS=(8.8.8.8 9.9.9.9 1.1.1.1)

echo "== [0] 负对照：随机子域必须是 NXDOMAIN，否则存在泛解析"
RAND="zz$(date +%s)random-nope.$DOMAIN"
dig +short "$RAND" @8.8.8.8 | sed 's/^/   wildcard? /'
dig +noall +comments "$RAND" @8.8.8.8 | grep -i status | sed 's/^/   /'

echo "== [1] 逐个候选子域：A + CNAME（记录每个解析器的结果）"
for p in "${PREFIXES[@]}"; do
  h="$p.$DOMAIN"
  a=$(dig +short A "$h" @8.8.8.8)
  [ -z "$a" ] && continue
  echo "--- $h"
  echo "   A(8.8.8.8)     : $(echo $a)"
  echo "   CNAME          : $(dig +short CNAME "$h" @8.8.8.8 | tr '\n' ' ')"
  for r in "${RESOLVERS[@]}"; do
    echo "   A($r)"$'\t'"  : $(dig +short A "$h" @"$r" | tr '\n' ' ')"
  done
  # 私有地址判定
  if echo "$a" | grep -Eq '^(10\.|192\.168\.|172\.(1[6-9]|2[0-9]|3[01])\.)'; then
    echo "   >>> RFC1918 命中：内网坐标泄露"
  fi
  if echo "$a" | grep -qi 'elb\..*amazonaws\.com'; then
    echo "   >>> 内网 ELB CNAME：可读出云 region"
  fi
done

echo "== [2] 抽样直连私有地址（期望 timeout —— 这是正确现象，不是失败）"
# timeout 3 bash -c "</dev/tcp/10.32.136.147/443" && echo open || echo "closed/timeout (预期)"

# ============================================================
# 案例 B：管理后台 admin ELB（finding 924 / 2026-11-15）
# 目标区 bitradex.com；乱码子域直接把「管理后台」的用途写进了 ELB 名字
# ============================================================
# $ dig +short @8.8.8.8 A xzazoupiygcuesw.bitradex.com
# internal-k8s-default-admin-e4a3c5e1a9-2079520833.ap-northeast-1.elb.amazonaws.com.
# 10.18.142.199
# 10.18.156.56
# 10.18.166.6
#
# $ dig +short @1.1.1.1 A xzazoupiygcuesw.bitradex.com      # 结果一致 → 非本地 split-DNS 假象
#
# 同族记录（同一次被动枚举所得，均为 RFC1918 或内网 ELB CNAME）：
#   ft1.bitradex.com              → 10.28.24.75
#   admin.bitradex.co             → k8s-ingressn-innering-a106c0b9e3-4f6b1d9d9d99d30a.elb.ap-northeast-1.amazonaws.com.
#                                   10.18.129.209
#   admin.bitradex-test.com       → 10.9.173.162
#
# 判读：
#   - CNAME 里的 "internal-k8s-default-admin" 是管理后台 K8s 命名空间/ELB 语义，等价于告诉你入口用途；
#   - 10.18.142.x / 10.18.156.x / 10.18.166.x 是 ELB 的三可用区节点，10.18.129.x 是 ingress 内网段；
#   - ap-northeast-1 定位云区域，可回头在该区找同组织的 S3 / ECR / RDS 资源；
#   - 这批坐标的唯一价值是与已拿到的内网能力（S3 中的网关 JWT 签名密钥、Redis 口令、DB 连接串、
#     SSRF、隧道）交叉，直接指向 admin 后端，而不是盲扫 10/8。
#
# 结论：记录泄露成立（可被公网任何人被动获取）；但内网地址外部不可路由，
#       不得表述为「可直接访问」，后续访问必须经由授权的内网入口。