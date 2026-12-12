# ingress-nginx controller 状态端口 10254 公网无鉴权暴露 /metrics

## 一句话结论

目标把 ingress-nginx controller 的 `--status-port`（默认 10254）直接绑在公网 IP 上：无认证、无来源限制，
任何互联网主机 `GET /metrics` 即得 `200` + 全量 Prometheus 指标（本例单次响应 173,885,223 字节）。
泄露内容包括：控制器精确版本与 build commit、Go 版本、controller 命名空间与 Pod 名、
**全部 Ingress 的 host / namespace / service / path 映射**、上游 endpoint 健康状态、
以及按 host / status 维度的全量请求量分布（可判业务规模与真实暴露面）。

这是**暴露面 + 信息泄露**，本身不等于代码执行；但它给出后续打点的完整目录。

## 前置条件

- 目标 `<IP>:10254/tcp` 公网可达（设计上只应由集群内 Prometheus 抓取）。
- **零凭据**：不需要 Authorization / Cookie / token。
- **必须直连**：先 `unset https_proxy HTTPS_PROXY http_proxy HTTP_PROXY all_proxy ALL_PROXY NODE_USE_ENV_PROXY`，
  curl 加 `--noproxy '*'`。走本机或平台 mitm 代理常得 502 / 000 / TLS EOF（假阴性第一名）。
- 响应可能几百 MB 且 `Transfer-Encoding: chunked`：**不要整包下载**，用 Range 限流（见下）。

## 步骤

### S0 端口发现

```bash
nmap -Pn -p 10254 --open <IP>
# 或直接建连
timeout 5 bash -c "echo > /dev/tcp/<IP>/10254" && echo OPEN
```
云原生目标里 10254 / 8443 / 6443 / 9100 / 3000 一并纳入端口清单。

### S1 一发定性（只取前 60KB，别拉全量）

```bash
unset https_proxy HTTPS_PROXY http_proxy HTTP_PROXY all_proxy ALL_PROXY NODE_USE_ENV_PROXY
IP=<TARGET_IP>
curl -sS --noproxy '*' --max-time 20 -r 0-59999 -o metrics_sample.txt \
  "http://$IP:10254/metrics" -A "<桌面浏览器 UA>" \
  -w '[HTTP=%{http_code} SIZE=%{size_download}]\n'
# 服务端不支持 Range 或仍吐全量时，改用流式截断：
# curl -sS --noproxy '*' --max-time 20 "http://$IP:10254/metrics" | head -c 60000 > metrics_sample.txt
```

实测回显形态：

```
[HTTP=200 SIZE=60000]
Content-Type: text/plain; version=0.0.4; charset=utf-8; escaping=underscores
Transfer-Encoding: chunked          # 完整 Content-Length: 173885223

nginx_ingress_controller_build_info{build="<commit>",controller_class="k8s.io/ingress-nginx",
  controller_namespace="ingress-nginx",controller_pod="ingress-nginx-controller-<suffix>",
  release="v1.15.1",repository="https://github.com/kubernetes/ingress-nginx"} 1
go_info{version="go1.26.1"} 1
```

### S2 判据（缺一不可）

1. HTTP `200`（不是 401/403），`Content-Type` 为 `text/plain; version=0.0.4`（Prometheus 文本格式）；
2. 命中 `nginx_ingress_controller_build_info` → 拿到 `release` / `controller_namespace` / `controller_pod`
   （Pod 名可推 Deployment 命名规范，版本可决定后续能不能打已知 CVE）；
3. 命中带 `host=` / `namespace=` / `ingress=` / `service=` / `path=` 标签的指标族 → 集群 Ingress 拓扑；
4. 负控：`GET /` 与 `GET /nginx_status` 返回 `404 page not found`（19B、`X-Content-Type-Options: nosniff`），
   说明只暴露 metrics 面，不是普通反代站；若 `/metrics` 也要 401/403，则暴露面不成立（已加 basic auth / NetworkPolicy）。

### S3 拓扑抽取

```bash
grep -o 'host="[^"]*"'      metrics_sample.txt | sort -u
grep -o 'namespace="[^"]*"' metrics_sample.txt | sort -u
grep -o 'ingress="[^"]*"'   metrics_sample.txt | sort -u
grep -o 'service="[^"]*"'   metrics_sample.txt | sort -u
grep -o 'path="[^"]*"'      metrics_sample.txt | sort -u
```

- 前 60KB 若只有 `go_*` / `process_*` 而没有 `nginx_ingress_controller_*`，说明标签在响应后段：
  用 `-r` 分段抓（`0-59999`、`60000-119999`、…）或流式 `| grep -m 200` 后 `timeout` 截断。
- `nginx_ingress_controller_requests{host=...,status=...}` 的累计值可判每个 vhost 的业务量级，
  `nginx_ingress_controller_upstream_server_*` 可判上游健康与真实后端端点。

### S4 与 8443 admission webhook 的区分

同一主机常同时暴露 8443（admission webhook）。两者是**独立缺陷**，分开取证：

```bash
curl -sk --noproxy '*' -o /dev/null -w '8443/metrics -> %{http_code} %{size_download}B\n' https://$IP:8443/metrics
# 实测 400 + Content-Length: 0（webhook 不提供 metrics）—— 反证 10254 的 200 是独立放行，不是误判
```

- 若 `release` **≥ 修复版本**（如 v1.15.1），IngressNightmare 四条路线（CVE-2025-1974 / 24514 / 1098 / 1097）已修，
  **不要在注入 payload 上耗请求**，只作信息面记录。
- 若 `release` 较旧，转入 8443 admission webhook 条目按注入路线试；
  本 KB 有同主机的 8443 未鉴权条目（`ingress-nginx-admission-webhook-8443-public-unauth-admission`）可对照。

## 失败时的常见原因

| 现象 | 原因 |
|---|---|
| `000` / TLS EOF / `502` | 走了本机/平台代理，必须 `--noproxy '*'` + unset 全部 `*_proxy` |
| `401` / `403` | 该实例已加 basic auth 或 NetworkPolicy 来源限制，暴露面不成立 |
| `404 page not found` 但端口开着 | 路径打错（应是 `/metrics`），或 10254 上是别的 exporter |
| `200` 但只有 `go_*` / `process_*`，无 `nginx_ingress_controller_*` | 打到的是通用 metrics exporter（如 kube-state-metrics），不是 ingress controller |
| 下载卡住 / 超时 | 全量太大（本例 173MB），必须 Range 或流式截断 |
| 端口不通 | 只监听 ClusterIP，公网不可达 —— 本条目不适用 |

## 影响判定依据

1. 10254 是 controller 的默认 status 端口，设计上只在集群内部被 Prometheus 抓取；
   绑公网且无认证 = 把集群流量拓扑与版本面直接交给互联网。
2. 泄露高价值侦察数据：精确版本（对应 CVE 可用性）、Pod/命名空间（横向定位锚点）、
   全部 Ingress 的 host→service→path 映射（直接得到下一步打点清单）、上游健康与请求量分布（判业务规模）。
3. 与 8443 的对照（8443 `/metrics` 400 空体 vs 10254 200 全量）排除「通用反代」误判。

## 证伪条件

`GET http://<IP>:10254/metrics` 返回 401/403 或空体；或返回内容不含 `nginx_ingress_controller_build_info`
与任何 `host=`/`namespace=` 标签 ⇒ 本条结论不成立。

## 请求预算参考

单目标约 10 次请求即可定性：端口建连 2 + `/metrics` Range 取 1~3（分段）+ 负控 2（`/`、`/nginx_status`）
+ 8443 对照 1。串行间隔 ≥2s，全程只读、不下载全量、不做任何写入。