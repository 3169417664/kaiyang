# CloudNativePG admission webhook 公网暴露（NodePort 9443）

## 前置条件
- `<IP>:9443/tcp` 公网可达（K8s NodePort 段 30000–32767 常见的 CNPG webhook 发布口）
- 零凭据，无需 Cookie / Token / Authorization
- **必须直连**：`curl -sk --noproxy '*'`，并 unset 全部 `*_proxy`。平台 mitm 代理对非标准 HTTPS 端口常返回 502 / TLS EOF，是最常见的全阴性假结论来源。

## 复现步骤

### 1) 端口来源：全端口扫描
```bash
naabu -host <IP> -p - -rate 2000
# 命中 <IP>:9443
```

### 2) 核心判据：TLS 证书自证（一条命令定生死）
```bash
echo | openssl s_client -connect <IP>:9443 -servername x 2>/dev/null \
  | openssl x509 -noout -subject -issuer -dates
```
期望输出：
```
subject=CN=cnpg-webhook-service.cnpg-system.svc
issuer=OU=cnpg-system, CN=cnpg-ca-secret
notBefore=... notAfter=...
```
判读：`.svc` 后缀 + `cnpg-system` 命名空间 + `<cluster>-webhook-service` Service 名 + `cnpg-ca-secret` CA Secret 名，四者都是 CloudNativePG operator 的默认命名规范 ⇒ 直接坐实集群内存在 CNPG operator 与 `cnpg-system` 命名空间，无需任何凭据。

### 3) 判活面：非 AdmissionReview 路径应全 404
```bash
for p in / /version /healthz /api /api/v1/namespaces /livez /metrics; do
  curl -sk --noproxy '*' -o /dev/null -w "$p %{http_code} %{size_download}\n" "https://<IP>:9443$p"
done
```
期望全部 `404` + 19 字节 `404 page not found`（Go `net/http` 默认 404）。若出现 200/401/403 或明显不同体积，说明还挂了别的 handler，需单独列面。

### 4) 阴性对照：同宿主 kubelet 10250
```bash
for p in /healthz /pods /metrics /runningpods/; do
  curl -sk --noproxy '*' -o /dev/null -w "10250$p %{http_code} %{size_download}\n" "https://<IP>:10250$p"
done
```
期望 `401 Unauthorized`（12B）。用于证明「集群认证并非整体缺失」，9443 是某个 Service 被误发布成 NodePort 的独立配置问题，而不是 kubelet 同类匿名面。

## 判定标准
- **成立**：TLS 证书 subject/issuer 含 `.svc` + `cnpg-system` + `cnpg-ca-secret`；非 AdmissionReview 路径全 404/19B。
- **定级**：info-leak（low）。webhook 只消费 AdmissionReview POST，公网匿名无法构造被 apiserver 信任的请求，因此它是**集群拓扑坐标**（运营商 + 命名空间 + Service/Secret 名），不是独立可执行入口。
- **可继续的方向**：若后续拿到集群内 apiserver 凭据或能伪造 AdmissionReview（webhook CA bundle 信任链缺陷），才谈得上准入绕过；本条只登记暴露事实。

## 常见失败原因
1. **走代理** → TLS EOF / 000 / 502，全阴性。必须 `--noproxy '*'` 且 unset `http_proxy https_proxy all_proxy` 等。
2. **openssl 不带 `-servername`**：部分入口回默认证书或握手失败，取不到真实 CN。
3. **把 404 当成「没服务」**：Go 默认 404/19B 正是 webhook 正常表现，判定必须看证书而不是看 HTTP 200。
4. **与 kubelet 10250 混淆**：10250 若 401，说明 kubelet 认证正常，9443 需独立判定，不要把两者混为「集群无认证」。
5. **端口漂移**：NodePort 重建后会变，需重新全端口扫描。

## 关联价值
证书泄漏的命名空间/Secret 名可与同宿主 node_exporter(9100) metrics 的 `host=`/ClusterIP、cert-manager controller(8080) metrics 交叉定位；同段 3xxxx 的 NodePort 应批量复核，常见大量 200+空体 的未收敛面。