# OCSP 响应器对「从未签发」序列号返回 good（RFC 6960 unknown 语义丢失）

## 一句话
匿名向目标的 OCSP 响应器提交任意**从未签发过**的证书序列号，它回 `Cert Status: good`（应为 `unknown`）；
对 CRL 中真实吊销的序列号则正确回 `revoked` → 实现是「查不到即 good」。

## 前置条件
- OCSP 端点公网可达：`POST https://<OCSP_HOST>/ocsp`，`Content-Type: application/ocsp-request`。
- 能取到**签发该 CA 的证书**转 PEM 作 `-issuer`（常见位置：同站 `/certdata/*.crt`、leaf 证书 AIA 的 caIssuers URL、服务器发送的证书链）。
- openssl 1.1.1 / 3.x，curl。
- 有系统代理时加 `--noproxy '*'`，否则响应体可能被代理页替换造成假阴性。

## 复现步骤

### 1) 取 CA 证书
```bash
curl -sS -D ca.hdr -o ca.der 'https://<HOST>/certdata/AC%20IBERCAJABANCO%20Usuarios.crt'
file ca.der                      # DER Certificate
openssl x509 -inform DER -in ca.der -out ca.pem
openssl x509 -in ca.pem -noout -subject -dates
```

### 2) 构造任意垃圾序列号的 OCSP 请求
```bash
# 关键：-no_nonce，无 nonce 才能被多数响应器直接受理
openssl ocsp -issuer ca.pem -serial 0xDEADBEEF01 -reqout req.der -no_nonce
```

### 3) 提交（匿名，无任何认证）
```bash
curl -sS -D hdr.txt -o resp.der \
     -H 'Content-Type: application/ocsp-request' \
     --data-binary @req.der \
     'https://<OCSP_HOST>/ocsp'
head -1 hdr.txt                  # HTTP/1.1 200 OK
grep -i '^content-type' hdr.txt  # application/ocsp-response
wc -c resp.der                   # 实测约 1868B（含单个 BasicOCSPResponse 签名）
```

### 4) 解析响应
```bash
openssl ocsp -respin resp.der -issuer ca.pem -resp_text -no_nonce
```
期望（缺陷成立的形态）：
```
OCSP Response Status: successful (0x0)
Responder Id: ...
Produced At: ...
Certificate:
    Serial Number: DEADBEEF01
    Cert Status: good            <-- RFC 6960 应为 unknown
    This Update: <近期时间>
    Next Update: <近期时间>
Signature Algorithm: sha256WithRSAEncryption
```
同时响应里的签名证书字段会暴露内部 OCSP 主机名：
```
Certificate Subject: CN=IBPKIOCSP04.<domain>
Certificate Issuer:  CN=AC <CA_NAME>
Not Before / Not After: <短期轮换证书，通常 2 周>
```

### 5) 换序列号复现 + 做 revoked 对照（缺一不可）
```bash
for s in 0x0102030405 0x1122334455667788; do
  openssl ocsp -issuer ca.pem -serial $s -reqout r.der -no_nonce
  curl -sS -o rr.der -H 'Content-Type: application/ocsp-request' --data-binary @r.der 'https://<OCSP_HOST>/ocsp'
  openssl ocsp -respin rr.der -issuer ca.pem -resp_text -no_nonce | grep -E 'Serial Number|Cert Status'
done

# 对照：从该 CA 的 CRL 里挑一个真实吊销序列号
curl -sS -o ca.crl 'https://<HOST>/<crl-path>.crl'
openssl crl -inform DER -in ca.crl -noout -text | grep -m1 -A2 'Serial Number: 3B'
openssl ocsp -issuer ca.pem -serial 0x<REVOKED_SERIAL> -reqout rv.der -no_nonce
curl -sS -o rv_resp.der -H 'Content-Type: application/ocsp-request' --data-binary @rv.der 'https://<OCSP_HOST>/ocsp'
openssl ocsp -respin rv_resp.der -issuer ca.pem -resp_text -no_nonce
# 应看到: Cert Status: revoked / Revocation Time: <时间> / Revocation Reason: ...
```

## 判据
| 检查 | 结论 |
|---|---|
| 任意垃圾 serial → `Cert Status: good` | 语义丢失（unknown 被吞成 good） |
| `Cert Status: unknown` | 实现正常，本条不成立 |
| 垃圾 serial 恒 `good` 且 revoked 对照也回 `good` | 不是本条，是「全量恒 good」的更严重缺陷，另记 |
| 垃圾请求（非 DER）→ `30030a0101 malformedRequest` | 响应器本身活着，说明不是网络/前置拦截造成 |
| `unauthorized` / `tryLater` | 多半是漏 `-no_nonce` 或前置策略，不代表无缺陷 |

## 影响（可达面）
- **mTLS / 联邦 / 客户端证书鉴权**：只调 OCSP 查状态、不做 `verify` 签发链的应用，会把**非本 CA 签发**的任意证书判为有效（自签证书 + 任意序列号即可通过状态检查）。
- **OPSEC 削弱**：失去「该序列号是否由本 CA 签发过」的判定能力，无法用它区分真伪证书。
- **信息泄露**：响应中的签名证书 Subject 暴露内部 OCSP 主机名与命名规范（`IBPKIOCSP04.*`），可作为内网/资产测绘线索。
- 严重度评估为 low：本身不直接给账号，只有当对端“信任 OCSP 状态胜过签发链校验”时才升级。

## 常见失败原因
- 漏 `-no_nonce` → 大多数响应器回 `unauthorized (6)` / `tryLater (3)`。
- 只允许 POST（GET 形式 → 405/400）。
- `Content-Type` 写成 `application/ocsp-response` → 400。
- 请求体被 shell 转义/换行破坏 → `malformedRequest`（这也是一条可用的负控：证明端点活着）。
- `-issuer` 用错证书（不是序列号所属 CA）→ 部分实现回 `unauthorized`，与缺陷无关。
- 前置 WAF/CDN（Imperva/CF）拦 POST 时：`--resolve <host>:443:<源站IP>` 直连源站，或换出口 IP 重试。

## 加固建议（给防守方）
- 响应器须区分「未签发」与「已签发未吊销」：对非本 CA 签发/不存在的序列号返回 `unknown`，不得回 `good`。
- 依赖方不得以 OCSP good 替代签发链 + SAN/EKU 校验；必须同时校验 issuer 链到受信根。