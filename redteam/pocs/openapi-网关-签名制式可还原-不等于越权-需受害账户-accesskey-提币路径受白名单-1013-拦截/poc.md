目标: https://openapi.linkdevnetwork.com（Spring Cloud Gateway，/spot/v1、/fut/v1）
制式: X-Access-Key / X-Request-Timestamp(ms) / X-Request-Nonce / X-Signature=hex(HMAC-SHA256(secretKey, "k1=v1&k2=v2&timestamp=<ms>"))，参数按 key 字典序，无参时 canon="&timestamp=<ms>"。

实测结论（2026-11-03）:
1) 持有自建 dev key（id=121，账号 13000000000/3000063）可签名成功: GET /spot/v1/u/balance/spot → code=0，读到 USDT 0.73/BTC 0.16968；/fut/v1/position/list → 2 笔持仓。但这是操作者自有测试账户，不构成越权。
2) 提币/划转/地址类路径全部 1013 {"code":1013,"msg":"Invalid access URL"}: /spot/v1/u/withdraw/create、/spot/v1/u/wallet/transfer、/fut/v1/withdraw/create。
3) 18 种绕过全失败: ../、%2e%2e、..%2f、//、尾斜杠、.json、;.css、%63/%75 编码、大小写、%00、X-Original-URL、X-Rewrite-URL。对照 /spot/v1/u/trade/order/create 回 405（handler 存在），说明 1013 是真白名单。
4) IDOR/租户: 向 /spot/v1/u/balance/spot 注入 userId/uid/accountId/tel/userName 与 tenantId=0/2/4/5，回包仍为本人数据；参数被忽略。
5) key 管理面 /uc/u/apiUser/list 严格按会话用户隔离；B 操作 A 的 key 回 "The record was not found"。

判据: 签名算法公开不是漏洞；只有当 (a) key 属于他人/生产用户，或 (b) 白名单可绕过命中资金写接口，或 (c) 参数可切用户，才成立。
用法: 拿到任何 openapi key 先做三件事——列归属、测写路径、测 IDOR；本类网关的 /…/withdraw|transfer|address 是重点观察点。