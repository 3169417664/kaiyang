HB3 前端 chunk 还原的网关服务映射（公开前缀 https://hb3.redlink.com.ar/api/ → 内部 hb3services.h.ocpdqh.redlink.com.ar/<svc>）：
users→usuarios, cards→v2/ms-tarjetas, cardsLegacy→tarjetas, currencies→monex, accounts→cuentas,
configs→v2/ms-config/externo, loans→hb3-prestamos, payments→v2/ms-pagos,
products→productos_contratados, timedeposits→plazo-fijos, alerts→hb3-mya, echeq→echeq,
userconfigurations→v2/ms-configuracion-usuario

内部 ms-config 网关端点（经 /api/ms-config/ 公开路由）：
GET /configuracion?fiid=&key=        → 需 Bearer
GET /configuracion-all?fiid=&canal=  → 需 Bearer
GET /mensaje-error

鉴权顺序：设备头存在性（X-Device-Fingerprint 必需）→ Bearer（HB-BACKEND JWT）→ 业务。
租户配置面（匿名）：GET /api/hb3-config/config（X-Fiid 选择租户）与 /api/hb3-sfa/externo/config。
实证：hb3.redlink.com.ar 与 m.hb3.redlink.com.ar 同一后端，仅 fiid 0903(Banco Masventas)/0277(Banco Saenz) 返回完整配置（约 180KB/1700+键）；0027/027 返回 1420B 全空骨架（与随机 fiid 同形）。hb3services.h.ocpdqh.redlink.com.ar 公网 NXDOMAIN，已知同族公网 IP 上无该 vhost。