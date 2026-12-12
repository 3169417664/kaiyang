# 阴性结论：OBE haberes 生产 JWT 认证通过但业务上下文为空

## 结论
用 `/obe/modulos/haberes/` 生产 bundle 内硬编码的长期 JWT 访问 haberes BFF：
- **认证层：通过**。匿名 `acceso` 为 401，带 token 为 200；`datos_login` 回显该企业/用户。
- **授权层：未通过**。`acceso` 返回 `id_persona=0`，
  `permisos_habilitados` / `convenio_valido` / `cuentas_debito_con_permiso` / `sectores` 全 `null`。
- **数据面：空**。`lotes` 在 2000-01-01 ~ 2030-12-31 全时间窗、`incluirConfidenciales=true`、
  分页=1 时均返回 `[]`（2 字节）。

因此，「用该 token 读工资批次 / 受益人 / CBU / 金额」这条路**已证否**，至少对该 token、该模块不成立。

## 复现步骤
```http
### 1) 授权上下文
GET /obe/modulos/haberes/api/v1.0/acceso HTTP/1.1
Host: <OBE_HOST>
Authorization: Bearer <BUNDLE_JWT>
accept: application/json
x-canal: OBE

HTTP/1.1 200
{"ventana_horaria_rango":{"desde":8,"hasta":20},"ventanta_horaria_activa":false,
 "tyc_aceptados":null,"tyc_vigente":null,"permisos_habilitados":null,
 "convenio_valido":null,"cuentas_debito_con_permiso":null,"sectores":null,"id_persona":0}
```
```http
### 2) 身份服务对照（证明 token 本身有效）
GET /obe/modulos/haberes/api/v1.0/datos_login HTTP/1.1
Host: <OBE_HOST>
Authorization: Bearer <BUNDLE_JWT>
accept: application/json

HTTP/1.1 200
{"id_persona":"14***","cuit":"30***","razon_social":"<REDACTED_ENTERPRISE>",
 "numero_documento_usuario":"30***","nombre_usuario":"<REDACTED_USER>"}
```
```http
### 3) 数据面（恒空）
GET /obe/modulos/haberes/api/v1.0/lotes?pagina=1&tamanoPagina=1
    &fechaDesde=2000-01-01&fechaHasta=2030-12-31&incluirConfidenciales=true HTTP/1.1
Host: <OBE_HOST>
Authorization: Bearer <BUNDLE_JWT>
accept: application/json

HTTP/1.1 200
[]
```

## 判据
- `acceso` 200 且 `id_persona=0`、权限字段全 null → 该会话在 haberes 业务库中没有 persona。
- `datos_login` 200 且有企业/用户 → token 签名与身份 claims 被接受，不是 token 失效。
- `lotes` 恒 `[]` → 不是时间窗/分页问题，是授权上下文缺失。

## 常见误判
1. 看到 `acceso` 200 就认为「能读代付数据」——错，业务 JSON 里 `id_persona=0` 才是关键。
2. 反复换 `fechaDesde/fechaHasta`、加大 `tamanoPagina`——同一 token 下无意义，只会消耗请求预算/触发限速。
3. 把 401 与 200 混为一谈——匿名 401、带 token 200 只能证明「认证被接受」。
4. 改 payload 的 usuario/id_persona 试图提权——签名层有效，改则 401；无 HS256 密钥无法伪造。

## 后续可行方向（非本条结论）
- 换其他 OBE 模块（不同 BFF 的 personId 映射可能不同，参见 comercio-exterior 条目）。
- bundle 重新构建后 token 可能轮换，重新下载一次排除旧 token 半失效。
- 写面 `POST /v1.0/alta`、`POST /v1.0/lotes/{nroLote}/anulacion` 可行性未知，
  仅在书面授权下用最小金额/白名单 CBU 验证，否则不要发送。