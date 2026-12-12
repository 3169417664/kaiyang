# 结论（负面/关闭机理）

OBI 门户生产 bundle 内联的测试环境 JWT（Keycloak `-Test` realm，issuer=`http://host.docker.internal:8080/auth/realms/REALM-Test`）**不能**作为 Bearer 访问生产业务模块 BFF。

## 实测矩阵（2026-11-09，intent 15714）

对 5 条已知业务读路径，每端点 3 变体（A=无 Bearer / B=仅 Bearer / C=Bearer + `X-Canal:obi`+`X-Usuario:fe-usuarios`+`X-Aplicacion:fe-usuarios`），间隔 2.6s，共 16 次：

| 端点 | A | B | C | 备注 |
|---|---|---|---|---|
| /obi/pagos/api/cuentas | 401/0B | 401/0B | 401/0B | B/C `WWW-Authenticate: Bearer error="invalid_token", ... issuer '...REALM-Test' is invalid` |
| /obi/tarjetas/api/usuario | 401/0B | 401/0B | 401/0B | A 的 `WWW-Authenticate: Bearer, Bearer` = 两层认证 |
| /obi/transferencias/api/destinatarios | 401/0B | 401/0B | 401/0B | 同上 issuer 拒绝 |
| /obi/inversiones/fondos-comunes/api/ | 401/138B | 401/138B | 401/138B | 三变体逐字节同形，{"estado":"Unauthorized","codigo":401,"tipo":"NEGOCIO",...} 不解析 Authorization |
| /obi/cuenta-producto/api/ | 401/98B | 401/98B | 401/98B | Spring 默认体，仅 timestamp 不同，完全忽略 Bearer |
| 控制组 /obi/transferencias/api/usuarios/info | - | 401/0B | - | 同一 invalid_token/issuer 拒绝，证明服务端确实验签/验签发方 |

零端点由 401 变 200，零业务 JSON。

## 判据

- `WWW-Authenticate: Bearer error="invalid_token" ... The issuer 'http://host.docker.internal:8080/auth/realms/REALM-Test' is invalid` = 生产 issuer 白名单生效的直接证据（错误形态差分，而非泛化 401）。
- 不带 token 与带 token 的响应体逐字节相同（inversiones/cuenta-producto）= 该模块根本不读 Authorization。

## 复用建议

1. 不要再把该测试 JWT 投向生产 BFF 的 Bearer 面（已覆盖 pagos/tarjetas/transferencias/inversiones/cuenta-producto + 历史 usuarios/info）。
2. `/obi/cuenta-producto/api/` 是独立 Spring 数据面、与 NEGOCIO 信封不同源；若将来取得任何合法 issuer 令牌，优先用它验证。
3. bundle 硬编码测试 JWT 本身仍属 info-leak（持续随构建下发，含内部 IdP/域名/员工 id_persona），但不能兑换生产会话。