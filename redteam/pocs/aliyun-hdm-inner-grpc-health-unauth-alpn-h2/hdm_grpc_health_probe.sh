# 阿里云 HDM 内网主控 gRPC 控制面（:80 TLS + 强制 ALPN=h2）无鉴权探测

## 0. 结论与边界

- 100.100.80.120 / 100.100.80.177 的 **80/tcp 不是 HTTP**，是 **TLS1.3 + 强制 ALPN=h2 的 gRPC server**。
- 同 VPC 任意主机**无任何凭据**即可调用 `grpc.health.v1.Health/Check`，返回
  `grpc-status: 0` + `SERVING`（body `00 00 00 00 02 08 01`）。
- 两台主机（`master-hdm-inner.us-west-1.aliyuncs.com` 形态自签证书，`OU=HDM,O=Alibaba`）
  响应**逐字节相同** ⇒ 同一构建 / 同一套主控。
- 边界：**health 通 ≠ 能改配置**。该实例无 gRPC reflection、无 channelz，
  服务名清单必须外部供给，因此本次只证明"控制面方法面可达 + 服务健康态可读"，
  不要把它写成 RCE / 配置篡改。

## 1. 前置条件

1. 从同 VPC / 云内网段能直连 `<IP>:80`（本例为已控阿里云 ECS 上的 root/admin shell）。
2. 客户端**必须协商 ALPN=h2**。不带 ALPN 或只带 `http/1.1` 时，服务端 TLS 握手后
   **立即 FIN、0 字节**——这就是早期"握手成功后全静默"的真因，别误判为私有协议或防火墙。
3. `curl` 需要 8.x + nghttp2（`curl -V` 里能看到 `HTTP2`），并全程 `-k --noproxy '*'`。

## 2. 探针脚本

```bash
#!/usr/bin/env bash
# usage: bash hdm_grpc_health_probe.sh <IP> [SNI]
set -u
IP="${1:?usage: $0 <IP> [SNI]}"
SNI="${2:-master-hdm-inner.us-west-1.aliyuncs.com}"
CURL="curl -sk -m 8 --noproxy *"

echo "=== 1) TLS 指纹 + ALPN 协商（关键：-alpn h2） ==="
echo | openssl s_client -connect "${IP}:80" -servername "$SNI" -alpn h2 -brief 2>&1 \
  | sed -n '1,12p'
# 期望：CONNECTION ESTABLISHED / Protocol version: TLSv1.3 /
#       CN=master-hdm-inner.<region>.aliyuncs.com / ALPN protocol: h2

echo "=== 2) GET / over h2 —— 证明是 gRPC server ==="
$CURL --http2 --resolve "${SNI}:80:${IP}" "https://${SNI}:80/" -o /dev/null -D - \
  | sed -n '1,10p'
# 期望：HTTP/2 415 ; content-type: application/grpc ;
#       grpc-status: 3 ; grpc-message: invalid gRPC request content-type ""

echo "=== 3) 匿名 Health/Check ==="
# gRPC 帧：compressed_flag(1B)=00 | length(4B)=00000002 | msg = 0a 00 (service 字段空串)
printf '\x00\x00\x00\x00\x02\x0a\x00' > /tmp/hc.bin
$CURL --http2 --resolve "${SNI}:80:${IP}" \
  -H 'content-type: application/grpc' \
  -H 'te: trailers' \
  -X POST --data-binary @/tmp/hc.bin \
  "https://${SNI}:80/grpc.health.v1.Health/Check" \
  -o /tmp/hc.out -D - | sed -n '1,10p'
echo "--- body(hex) ---"; xxd -p /tmp/hc.out
# 命中：HTTP/2 200 ; grpc-status: 0 ; body = 00000000020801  → HealthCheckResponse.SERVING

echo "=== 4) 反向对照：不给 ALPN，应 0 字节即断 ==="
timeout 5 bash -c "echo | openssl s_client -connect ${IP}:80 -servername ${SNI} -brief" 2>&1 \
  | sed -n '1,6p'
```

## 3. 实测回显（脱敏后保留结构）

```
# (1)
CONNECTION ESTABLISHED
Protocol version: TLSv1.3
ALPN protocol: h2
Peer certificate: CN = master-hdm-inner.us-west-1.aliyuncs.com
                OU = HDM, O = Alibaba

# (2)
HTTP/2 415
content-type: application/grpc
grpc-status: 3
grpc-message: invalid gRPC request content-type ""

# (3)
HTTP/2 200
content-type: application/grpc
grpc-status: 0
00000000020801        # HealthCheckResponse{ status: SERVING }
```

## 4. 无反射 / 无 channelz（已证否，别再重试）

| 请求 | 结果 |
|---|---|
| `/grpc.reflection.v1alpha.ServerReflection/ServerReflectionInfo` | `grpc-status: 12` unknown service |
| `/grpc.reflection.v1.ServerReflection/ServerReflectionInfo` | `grpc-status: 12` unknown service |
| `/grpc.channelz.v1.Channelz/GetServers` | `grpc-status: 12` unknown service |

所以：**枚举不了方法面**。要往下打只能从外部获取服务名/方法名（客户端二进制、
HDM 控制台前端 bundle、同 VPC 其他主控配置），否则停在"可达 + 健康态"这一步。

## 5. 失败排查

| 现象 | 原因 |
|---|---|
| `TLS 握手完成但 0 字节 / 立刻 FIN` | **没带 ALPN=h2**（最常见），或带了 `http/1.1` |
| `ssl3_get_record: wrong version number` | 用 `http://` 打了 TLS 口 |
| `HTTP/2 200` 但 body 不是 gRPC 帧 | 用了 `--http1.1` 或 curl 无 nghttp2 |
| `grpc-status: 3 invalid gRPC request content-type` | 缺 `content-type: application/grpc` |
| `grpc-status: 12 unknown service` | 服务名拼错，或该实例没开该服务 |
| 连接超时/拒绝 | 不在同 VPC，或安全组未放行；先用 `nc -zv IP 80` 分层 |
| 结果与预期不符但本机有 HTTP 代理 | 忘加 `--noproxy '*'`（代理会吞 CONNECT/ALPN） |

## 6. 误报判别

- 只有"能 TLS 握手"**不算洞**——很多内网服务都自签。
- 必须有 (2) 的 `415 + application/grpc` 或 (3) 的 `grpc-status: 0`，才能定性为
  "gRPC 服务未鉴权可达"。
- `SERVING` 只说明健康检查方法未鉴权；把其余方法是否未鉴权写成结论前，必须先拿到方法名并实测。
