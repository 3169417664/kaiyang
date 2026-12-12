# RedLink eCheq clientId/secret 的真实用法（阴性结论 + 正确跑法）

## 结论
- `echeq_clientId` / `echeq_clientSecret`（MV_Link.yml 里的默认值明文）**不是**标准 OAuth2 client credentials。
- `https://api.redlink.com.ar` 是 IBM API Connect 边缘，以下 token 候选全部返回 **404 / 115B**：
  `{ "httpCode":"404", "httpMessage":"Not Found", "moreInformation":"The requested URL was not found on this server" }`
  - POST /oauth/token
  - POST /echeq/oauth/token
  - POST /echeq/v1/oauth/token
  - POST /v1/oauth/token
  - POST /token
  （body 均为 grant_type=client_credentials&client_id=...&client_secret=...）
- 正确用法：把这对值作为 **X-IBM-Client-Id / X-IBM-Client-Secret** 请求头，配合机构 mTLS 客户端证书，
  直接打 `https://bancos.integracion.redlink.com.ar/bancos/chequeselectronicos/2/0/0`。

## 最小验证
```bash
TS=$(date -u +%Y%m%d%H%M%S)000; REQ=$(cat /proc/sys/kernel/random/uuid)
curl -sS -w '\nHTTP=%{http_code} SIZE=%{size_download}\n' \
  --cert 903.pem --key 903.pem \
  -H 'Accept: application/json' -H "cuit: <PARTY_CUIT>" \
  -H "X-IBM-Client-Id: <ECHEQ_CLIENT_ID>" \
  -H "X-IBM-Client-Secret: <ECHEQ_CLIENT_SECRET>" \
  -H "codigoBCRA: <ORG_CODE>" -H "requerimientoId: $REQ" -H "timestamp: $TS" \
  "https://bancos.integracion.redlink.com.ar/bancos/chequeselectronicos/2/0/0/cheques/<CHEQUE_ID>?moneda=032"
```
判据：缺 cuit → 400 `003_CUIT_INVALIDO`（说明 TLS 与 client 凭据已被接受）；当事方 cuit → 200 全量明细；
非当事方 cuit → 400 `038_CHEQUE_INEXISTENTE`。

## 坑
- 直接用多条目 PKCS#12（truststore.jks）作 --cert 会因选错证书得到 `Empty reply from server`；
  按 friendlyName 抽出单条 key+leaf cert 再用才稳定。
- `api.redlink.com.ar` 可达但 404 是 IBM APIC 默认页，别把它当「端点存在但参数错」。
- 该凭据离开机构 mTLS 证书单独使用没有任何业务能力（TLS 层就被拒）。