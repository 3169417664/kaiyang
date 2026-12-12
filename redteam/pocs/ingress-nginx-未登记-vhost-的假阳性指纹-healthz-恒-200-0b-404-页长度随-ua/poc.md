## 场景
在 K8s ingress（ingress-nginx）上做 vhost 级未登记上游发现，不依赖 DNS，直接打 IP 路由层。
目标域 *.vaultmoney.io，ingress IP 13.49.29.39 / 13.51.100.97 / 16.16.114.61（AWS eu-north-1，三副本同配置）。

## 实测数据（2026-11-12）
| host | /healthz | / | /assets |
|---|---|---|---|
| admin.vaultmoney.io（已登记） | 200 / 5B / application-octet-stream / "alive" | 200 / 501 / text/html (SPA) | 301 → http://admin.vaultmoney.io:8080/assets/ |
| client.vaultmoney.io（已登记） | 200 / 5B / "alive" | 200 / 503 / text/html (SPA) | 301 → http://client.vaultmoney.io:8080/assets/ |
| 78 个候选名（grafana/prometheus/argocd/jenkins/harbor/minio/vault/keycloak/api/ops/gw/bo/signer/…） | 200 / 0B / text/html | 404 / 548 / text/html nginx 默认页 | 404 / 548 |
| 随机 32 位名（负控） | 200 / 0B / text/html | 404 / 146（短 UA）或 548（Chrome UA） | 同左 |
| crm / partner（Azure SWA，不经此 ingress） | 200 / 0B | 404 | 404 |

结论：该 ingress 只登记了 admin/client 两个 host，无泛 vhost、无运维面板类未登记上游。

## TLS 判据（最强，本次全部复用）
- 未登记 SNI / 空 SNI / 直连 IP:443 → subject & issuer 均为 O=Acme Co, CN=Kubernetes Ingress Controller Fake Certificate，SAN=DNS:ingress.local
- 已登记 host → 真实证书：admin.vaultmoney.io、client.vaultmoney.io 各为 Let's Encrypt(CN=YR2) 单域名证书，SAN 仅含自身
- ingress-nginx 按 host 选证书，因此「看到假证书 = host 未在 ingress 登记」，1 次握手就能判定，且不受路径收窄（只登记 /grafana 而无 /）干扰

## 复现脚本骨架
```bash
IP=13.49.29.39
probe(){ # $1=hostname
  echo | timeout 12 openssl s_client -connect $IP:443 -servername $1 2>/dev/null \
    | openssl x509 -noout -subject 2>/dev/null            # 期望：假证书=Fake Certificate
  curl -sSk --noproxy '*' -A "$ARTEX_UA" --resolve $1:443:$IP --max-time 12 \
    -o /tmp/b -w '%{http_code} %{size_download} %{content_type}\n' https://$1/healthz
  xxd /tmp/b | head -1                                    # 真上游：616c697665 "alive"
  curl -sSk --noproxy '*' -A "$ARTEX_UA" --resolve $1:443:$IP -D - -o /dev/null \
    https://$1/assets | grep -Ei '^(HTTP|location)'
  sleep 1.25
}
```

## 判读口径
- 命中（真上游）需同时满足：/healthz 200 且 5B 且 application/octet-stream；或 / 返回固定长度 SPA index（非 404 nginx 页）；或 /assets 返回 301 且 Location 带上游端口
- **仅 200 不构成命中**（未登记 host 也是 200）
- **长度数字必须连同 UA 一起记**：146B 与 548B 是同一张 nginx 404 页，差别只在 friendly-error padding
- 路径收窄型 vhost 是本 oracle 的盲区（只登记 /grafana 而无 / 路由时，/、/healthz、/assets 三处都与未登记同形），用 TLS 证书判据补齐
- 只监听明文 80 的 vhost 不在 443 判据覆盖范围内