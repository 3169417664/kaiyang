# bee3：预认证 SFA 令牌与 09 门的真实边界（负面/纠偏条目）

## 判据（实测）

| 动作 | 结果 |
|---|---|
| POST /sfa-bee/rest-api/sfa/alias（alias+CUIT+CUIL，无任何认证头） | 200 `{"codigoResultado":"00","sfaToken":"..."}`，payload `OTP_VALIDADO=false`、`AUTORIZADO=false`、exp≈+300s |
| 带该 token → POST /usuarios-bee/rest-api/usuario-bck/atributos（含 cuit/cuil/contexto） | **403** `{"codigoResultado":"09","descripcionResultado":"Su sesión esta vencida"}` |
| POST /usuarios-bee/rest-api/usuario/empresas：无头 / `SFA-Authorization: x` / 真实匿名 token | 三者均 **405**（空体） |

## 结论

1. `sfaToken` 只是「SFA 交易前置」，业务闸按 OTP 校验 fail-closed —— 拿到它不等于拿到会话，`/alias` 的价值止于 PII 泄露与 alias/用户名 oracle。
2. `/usuario/empresas` 是 **GET**；POST 返回 405，且 405 在 09 门求值之前返回，所以用 POST 时三种情形无差别。要以 GET 测「任意非空 SFA-Authorization 头越过 09 门」，即便成立也只证明网关只做存在性校验、后端报 500 NPE，不构成权限或数据访问。
3. 出口：bee3 对非 AR 出口基本只有超时；AR 住宅代理 TCP 命中率低（本次约 1/6）。平台默认代理（127.0.0.1:8788，出口 186.148.126.42）curl 可达（200/3s），但 python urllib 经其访问 bee3 反复 `context deadline exceeded`，批量脚本建议 curl 或直连重试。

## 复用建议

- 想推进 bee3 主线，方向应是 `OTP_VALIDADO=true` 的令牌来源（soft-token 绑定/otp 校验成功态），而不是继续在 09 门上做文章。