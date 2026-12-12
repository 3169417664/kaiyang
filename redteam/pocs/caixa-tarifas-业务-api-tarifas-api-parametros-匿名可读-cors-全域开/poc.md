# 业务 API /&lt;app&gt;/api/Parametros 匿名读 + CORS 全域开放

## 结论

- `GET /tarifas/api/Parametros`：**无任何凭据** → `HTTP/1.1 200`，`Content-Length: 1626`，参数 JSON。
- 同前缀 `Bancos`、`Tarifas`、`Comprovantes`、`Conta` 无 `token-sso` → `401 {"mensagem":"Não Autorizado. Token nulo.","tipo":"Erro"}`。
- `PUT /tarifas/api/Conta` 无 token → `401 {"mensagem":"Não autorizado.","codigo":401,"codigoHttp":401}`。
- 响应头：`Access-Control-Allow-Origin: *`、`Access-Control-Allow-Methods: *`、`Access-Control-Allow-Headers: Accept, token-sso`。

⇒ 单端点鉴权遗漏 + CORS 全域开放，内容为 UI/业务参数、无 PII ⇒ 低危信息泄露。

## 原始请求 / 响应

### A. 匿名读取（成立）

```http
GET /tarifas/api/Parametros HTTP/1.1
Host: servicebus4.caixa.gov.br
User-Agent: Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36
```

```http
HTTP/1.1 200 OK
Cache-Control: no-cache
Pragma: no-cache
Content-Length: 1626
Content-Type: application/json
Expires: -1
Server: Microsoft-IIS/10.0
X-AspNet-Version: 4.0.30319
Zs: SB4
Access-Control-Allow-Origin: *
Access-Control-Allow-Methods: *
Access-Control-Allow-Headers: Accept, token-sso
Date: Sat, 14 Nov 2026 05:45:59 GMT
```

Body（截断）：

```json
[
  {"chave": "etapa-identificacao-titulo-apresentacao", "valor": "Consulta Devolução"},
  {"chave": "etapa-identificacao-descricao-apresentacao", "valor": "Veja se foi realizada restituição de tarifa para o seu CPF."},
  {"chave": "link-autenticar", "valor": "Consultar"},
  {"chave": "identificacao-tarifas-creditadas", "valor": "Identificamos as tarifas abaixo vinculadas ao seu CPF."},
  {"chave": "mensagem-erro-descricao", "valor": "Solicitamos realizar nova pesquisa a partir de 1º de janeiro, quando novas tarifas serão divulgadas."},
  {"chave": "identificacao-tarifas-creditadas-descricao", "valor": "Confira a situação e os detalhes de cada lançamento."},
  {"chave": "indicar-conta-texto-explicativo", "valor": "Indicar Conta Texto Explicativo"}
]
```

### B. 兄弟端点对照（401）

```http
GET /tarifas/api/Bancos HTTP/1.1
Host: servicebus4.caixa.gov.br
```

```http
HTTP/1.1 401 Unauthorized
Content-Length: 69
Content-Type: application/json
Server: Microsoft-IIS/10.0
X-AspNet-Version: 4.0.30319
Zs: SB4
Access-Control-Allow-Origin: *
Access-Control-Allow-Methods: *
Access-Control-Allow-Headers: Accept, token-sso
```

```json
{
  "mensagem": "Não Autorizado. Token nulo.",
  "tipo": "Erro"
}
```

### C. 写端点对照（401）

```http
PUT /tarifas/api/Conta HTTP/1.1
Host: servicebus4.caixa.gov.br
Content-Type: application/json
Content-Length: 2

{}
```

```json
[
  {"mensagem": "Não autorizado.", "tipo": "Erro", "codigo": 401, "codigoHttp": 401}
]
```

## 上游发现路径（SharePoint 匿名元数据）

```http
GET /devolucao-tarifas/_api/web/AllProperties?$select=urlapitarifas,urlkeycloakjs HTTP/1.1
Host: www.caixa.gov.br
Cookie: security=true
Accept: application/json;odata=verbose
```

→ `200`，明文给出：

```json
{"urlapitarifas":"https://servicebus4.caixa.gov.br/tarifas","urlkeycloakjs":"https://login.caixa.gov.br"}
```

（该 SharePoint 匿名读取面本身的复用见知识库条目 `sharepoint-allproperties-webinfos-unauth-internal-api-map-an`。）

## token-sso 形态实测矩阵

| token-sso 取值 | 结果 |
|---|---|
| 不带头 | 200（Parametros）/ 401（Bancos 等） |
| 空值 / 单个空格 | 401「Não Autorizado. Token nulo.」 |
| `Bearer <jwt>` | 500 `{"Message":"An error has occurred."}` |
| `null` 字符串 / 垃圾串 / 无效 JWT | 500 同上 |
| alg=none 或弱密钥 HS256 伪造 JWT（signature 256×0x00） | 500 同上 |

⇒ 该网关只接受**原始 JWT**（无 `Bearer ` 前缀）；500 ≠ 鉴权通过，不要把 500 当利用成功。

## 已证否的升级路线

- 「从 Keycloak DCR 泄露 client_secret → client_credentials/换 token → 进入 business RP」**不成立**：相关 RP 客户端 `cli-web-wic` 为 public client，secret 不被校验。
- 该端点无 PII（仅文案/参数键值），不要据此升级为高危；风险主要在 CORS 放行 `token-sso` 头带来的跨界 token 复用面。

## 复现清单

1. 先确认匿名可达：Parametros → 200 + 1626B + ACAO `*`。
2. 必须做兄弟端点 401 对照，证明是单端点疏漏。
3. 记录 ACAH 是否包含 `token-sso`（决定 CORS 风险描述）。
4. 不要尝试写端点、不要爆破 token，只读。