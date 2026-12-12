# 华为云 OBS：客户端线路切换表 circuit.json 对象级匿名可读

## 结论
桶 `<BUCKET>.obs.<REGION>.myhuaweicloud.com` 上的 `/circuit.json` 为**逐对象 public-read**：
匿名 GET 直接返回 App 客户端线路切换表；同桶未知 key 回 403 AccessDenied（非 404 NoSuchKey），
说明桶级 ListBucket 关闭，可读面仅此一个已知键。

实测（2026-11-10，零凭据、无代理、UA=$ARTEX_UA）：

```
GET /circuit.json HTTP/1.1
Host: aivora-multiple-domains.obs.ap-southeast-3.myhuaweicloud.com
User-Agent: $ARTEX_UA
Accept: */*
Accept-Encoding: identity

HTTP/1.1 200 OK
Content-Type: application/json
Content-Length: 172
ETag: "2e27ba702ed9e4c974e9b1bf1f3f1c2b"
Last-Modified: Sat, 25 Apr 2026 08:59:32 GMT
Server: OBS
x-obs-request-id: 000001A1C465DD2A941F10171A5D2365

{
  "check_time": 120,
  "BASE_URL": [
    {"name": "线路1", "url": "<PROD_DOMAIN_1>"},
    {"name": "线路2", "url": "<PROD_DOMAIN_2>"}
  ]
}
```

泄露内容：两条生产线路根域 + 客户端健康检查周期（120s）。无内网地址、无 UAT 基址、无凭据。

## 复现步骤

### 1) 直接取对象
```bash
curl -sS -k --noproxy '*' -D - \
  "https://<BUCKET>.obs.<REGION>.myhuaweicloud.com/circuit.json"
```
判据：`200` + `Content-Type: application/json` + body 含 `BASE_URL` 数组。
（若本机有 TUN/fake-IP/全局代理，`--noproxy '*'` 不可省；requests 用 `trust_env=False`。）

### 2) 排除响应注入 / 缓存伪页
```bash
curl -sS -k --noproxy '*' -I \
  "https://<BUCKET>.obs.<REGION>.myhuaweicloud.com/circuit.json"
```
判据：`200` + `Content-Length` 与 GET 字节数一致 + 相同 `ETag` + `Server: OBS`。
实测：HEAD 回 200 / Content-Length 172 / 同 ETag `"2e27ba702ed9e4c974e9b1bf1f3f1c2b"`。

### 3) 判授权形态：逐对象 ACL vs 桶级开放
```bash
curl -sS -k --noproxy '*' -o /dev/null -w '%{http_code}|%{size_download}\n' \
  "https://<BUCKET>.obs.<REGION>.myhuaweicloud.com/zzq_nx_$(date +%s).json"
```
实测：`403|263`，body：

```xml
<Error><Code>AccessDenied</Code><Message>Access Denied</Message><RequestId>...</RequestId></Error>
```

读法：
- `403 AccessDenied`（未知 key）⇒ 桶存在 + ListBucket 关闭 + 逐对象 ACL → 可读面限于已知键。
- `404 NoSuchKey` ⇒ 反而更宽，转测 `?list-type=2&max-keys=100` 能否列全量。
- `404 NoSuchBucket` ⇒ 桶名或区域错配，先做桶判活（见 KB 1036 的多区域 + path-style 复核法）。

### 4) 同族键扩散（有界枚举）
只试业务上合理的同族名，不要无限跑字典：
`circuit_prod.json` / `circuit_uat.json` / `domains.json` / `domain.json` / `config.json` / `env.json` / `application.yml` / `backup.tar.gz`。
实测本桶 11 个 `circuit_*` / `domain(s)` 变体全 `403/263B`，仅 `circuit.json` 可读 → 收口。

### 5) UAT / 预发配置是否可取
```bash
curl -sS -k --noproxy '*' -D - \
  "https://aivora-uat-multiple-domains.obs.ap-southeast-3.myhuaweicloud.com/circuit.json"
```
实测：`404 / 337B / <Code>NoSuchBucket</Code><BucketName>aivora-uat-multiple-domains</BucketName>`
⇒ 该 UAT 桶公网从未创建（7 个区域 + path-style 均同），UAT 线路配置经此路径拿不到。

## 常见阴性原因（别误判）
1. **走了代理**：拿到的是代理拦截页或假 200，务必 `--noproxy '*'` / `trust_env=False`。
2. **用了 path-style**：`https://obs.<REGION>.myhuaweicloud.com/<BUCKET>/circuit.json`
   实测 `403 / 748B / <Code>VirtualHostDomainRequired</Code>`，必须用虚拟主机端点。
3. **区域写错**：回 `NoSuchBucket`，换 `ap-southeast-1/2/3/4`、`cn-north-4`、`cn-east-3`、`cn-south-1`、`af-south-1` 复核。
4. **打了自定义域**：`obs.<domain>` / CDN 回源会改写语义（回源头、缓存），判定前回到 OBS 原生端点复核。

## 影响
仅泄露线路/域名拓扑与客户端健康检查参数时定 **low**（未派生新动作：备用线路根域已在资产库完整测绘）。
若同族键能读到 AK/SK、数据库连接串、内网/UAT 基址，升级 high 并接 privesc 链。