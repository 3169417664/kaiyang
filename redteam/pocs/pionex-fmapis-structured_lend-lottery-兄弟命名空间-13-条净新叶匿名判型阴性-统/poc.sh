# fmapis structured_lend / lottery 净新叶匿名判型（阴性）

信道：https://br.pionex.com:443（SNI br）+ 显式 Host: www.pionex.com；匿名无 Cookie/token；单线程 2.6s；不跟随 3xx。

## 校准（全命中）
- GET /apis/wapi/v1/application?module_tag=spot → 200 / 87B / sha16 01550dd799866d7a（code:0）
- GET /financial/api/fmapis/v1/zzq28584-nx/ → 404 / 18B / sha16 99eb12f2ab3c4866（Go404）
- GET /financial/api/fmapis/v1/structured_lend/invest/paids/ → 401 / 98B / sha16 9a0a3b681f83f539（门禁）

## 13 条净新叶（方法取自 pay SDK StructuredLendApiClass/LotteryApiClass）
| method | path(user prefix /financial/api/fmapis/v1) | 结果 |
|---|---|---|
| GET | structured_lend/application/ | 401/98/9a0a3b68 |
| GET | structured_lend/product/ | 401/98/9a0a3b68 |
| GET | structured_lend/invest/seq_number/ | 401/98/9a0a3b68 |
| GET | structured_lend/invest/records/ | 401/98/9a0a3b68 |
| POST | structured_lend/invest/manual_repay/ {} | 401/98/9a0a3b68 |
| POST | structured_lend/invest/collect/ {} | 401/98/9a0a3b68 |
| POST | structured_lend/invest/ {} | 401/98/9a0a3b68 |
| POST | structured_lend/invest/close/ {} / {order_id:全零} | 401/98/9a0a3b68（无斜杠先 307） |
| GET | lottery/product/ | 401/98/9a0a3b68 |
| GET | lottery/product/prizeratio/ | 401/98/9a0a3b68 |
| GET | lottery/invest/ | 401/98/9a0a3b68 |
| GET | lottery/invest/records/ | 401/98/9a0a3b68 |
| POST | lottery/invest/ {} | 401/98/9a0a3b68 |

正文统一：{"code":40101630,"reason":"P_FINANCIAL_UNAUTHORIZED","message":"missing access token","data":null}

## 结论
handler 级鉴权遗漏未复现；这两个子族由边缘 APISIX per-path 插件统一拦截。阴性成立。
