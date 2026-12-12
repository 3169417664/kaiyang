## 场景
某品牌遗留/边缘域下的子域（形如 `api.<project>.<brand>.tech`）的 443 直接就是一台
kube-apiserver：无前置网关、无 IP 白名单、自签服务证书、跑在 GCE 上（外网 IP 35.233.125.198）。
同域其余 30 台主机 443 均 SYN 被过滤 —— 这是该域唯一的公网可达控制面。

## 判定链（全部匿名，零 Cookie / 零 Token）
1. **存活 + 身份**：`GET /healthz` → `200 ok`；`/livez`、`/readyz` 同为 `200 ok`。
2. **确认是 apiserver 而不是随便一个 web**：`GET /` → `HTTP/2 401`，body 是标准 kube Status：
   ```json
   {"kind":"Status","apiVersion":"v1","metadata":{},"status":"Failure",
    "message":"Unauthorized","reason":"Unauthorized","code":401}
   ```
   同时 `/version /api /apis /api/v1 /api/v1/namespaces /api/v1/pods /openapi/v2 /metrics`
   逐条均为 `401`、`157B`；**随机路径 `/zz-random-path-9q7` 也是 401** → 401 来自 apiserver
   统一鉴权链，不是路由差异，说明匿名面被完整关闭。
3. **证书指纹**：`openssl s_client` 取到自签证书
   ```
   subject=CN=34.76.107.43
   issuer =CN=19260c84-2252-49bb-9048-3f8f7b0e2a94   （自签，非公有 CA）
   notBefore=Nov  6 19:50:22 2026 GMT
   notAfter =Nov  6 19:52:22 2027 GMT
   SAN: DNS:kubernetes, DNS:kubernetes.default, DNS:kubernetes.default.svc,
        DNS:kubernetes.default.svc.cluster.local,
        IP:34.76.107.43, 34.118.224.1, 10.0.0.2, 35.233.117.199, 34.77.75.208
   Verify return code: 21 (unable to verify the first certificate)
   协议 TLSv1.3 / TLS_AES_128_GCM_SHA256
   ```
   SAN 里 `kubernetes.default.svc` 坐实组件身份；`10.0.0.2` / `34.118.224.1` 泄露
   service 网段与集群内地址，`34.76.107.43` / `35.233.117.199` / `34.77.75.208` 泄露节点外网 IP。
4. **公网可达交叉验证**：第三方出口（r.jina.ai）抓同一 URL 返回
   `net::ERR_CERT_AUTHORITY_INVALID` —— 外部网络能完成 TCP+TLS 并收到自签证书，
   排除"只有本机路由能到"的误判。

## 复现命令
```bash
H=api.golden-race.betika.tech

# 1) 健康探针
for p in healthz livez readyz; do
  printf '%-8s ' $p; curl -sk --noproxy '*' -w '[%{http_code}]\n' https://$H/$p
done

# 2) 版本/资源面矩阵（预期全 401 / 157B）
for p in "" version api apis api/v1 api/v1/namespaces api/v1/pods openapi/v2 metrics zz-random-path-9q7; do
  printf '%-22s %s\n' "/$p" "$(curl -sk --noproxy '*' -o /dev/null -w '%{http_code} %{size_download}B' https://$H/$p)"
done

# 3) 证书指纹 + SAN
echo | openssl s_client -connect $H:443 -servername $H 2>/dev/null \
  | openssl x509 -noout -subject -issuer -dates -ext subjectAltName

# 4) 换出口视角复核（可选）
curl -s "https://r.jina.ai/https://$H/healthz"
```

## 边界与结论
- 未做任何写操作、未提交任何 token、**未获得任何匿名资源数据**，全部资源面 401。
- 因此本条按 `info-expose / medium` 收口：**控制平面暴露面确认**，不是未授权数据读取。
- 后续可延展方向（都依赖外部凭据泄漏，不是爆破）：kubeconfig / SA token / client 证书
  在源码、CI、前端 bundle、GCS/S3 桶里回收；以及针对该 apiserver 版本的匿名鉴权类
  缺陷（如 6443/8080 匿名端口类历史问题）逐条核对 —— 但 `/version` 已 401，无法取版本，
  版本判断只能靠证书时间、证书 issuer 形态（uuid 形 issuer 属较新 kubeadm/cloud 签发）与
  错误信封字段间接推断，不要编造版本。

## 常见失败原因
1. **走平台/系统代理** → 对该 GCP 主机 TLS 握手失败或超时，得"打不通"的假阴性；
   必须 `curl --noproxy '*'`，openssl 用直连。
2. **没加 `-k`** → curl 报 `SSL certificate problem: self-signed certificate`。
3. **Host / SNI 写错** → 前置按 SNI 分流时返回别的站或 404；apiserver 走 HTTPS 必须带正确
   `-servername`。
4. **返回 403 而不是 401** → 大概率是前置网关/WAF 而非 apiserver，需再验证书 SAN 是否含
   `kubernetes.default.svc`。