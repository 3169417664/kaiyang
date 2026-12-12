阴性情报（2026-11-12 实测，task13）：Pionex 财务网关 fmapis 的 dual_auto/copy/origin 免鉴权 handler 族（bills / cycle/bills / invest / invests / actions）在 APISIX 侧只注册 GET。
信道：br.pionex.com:443 + 显式 Host: www.pionex.com（curl --http1.1，带 Sec-Fetch-* 与 Origin/Referer），匿名无 Cookie。
矩阵：5 handler × {POST/PUT/PATCH/DELETE json 空体, POST form-urlencoded 空体, POST + X-HTTP-Method-Override: GET} 共 30 发 → 21 发 404/18B/APISIX "404 page not found"（与随机叶 404 同 body），10 发 code=000 为 CloudFront POP 漂移抖动（复测即 404），0 发 405/400/200业务JSON/500。
决定性对照：同路径 .../origin/bills/ 无查询串 GET → 400 P_FINANCIAL_INVALID_ARGUMENT（Go validator 报 DualAutoInvestBillsReq.BuOrderType required，证明 GET 已达 handler）；同路径 POST → 404 APISIX（未达 handler）。
结论：方法维度封口，写语义不可达，不要再用 POST/PUT/PATCH/DELETE 或方法覆盖头打这一族；资金链路只能从 GET 读侧翻页扩字段。
旁证增量：GET .../origin/invest/?bu_order_id=<uuid>&bu_order_type=dual_auto 本轮返 200/3196B（早前记录为 401），读侧鉴权面在漂移。