# 实测矩阵（可直接复用的判据，不要在这台网关上浪费时间复刻 H5 信封）

| 形态 | 请求 | 结果 |
|---|---|---|
| 仅 encrypt-key | POST /AnMjSjfe87/<uuid>, body=base64(AES-256-ECB(json)), 头 encrypt-key+reqid | 426 62B {"message":"Please upgrade to encrypted requests.","code":426} |
| 仅 encrypt-key（wallet 前缀） | POST /MaILucV5CZ/<uuid>, 同上 | 426 62B |
| H5 规范落地 | POST /api/<uuid>, 同上 | 500 43B {"message":"未找到该资源","code":500}（/api 不过滤，但无 handler） |
| 混合：encrypt_p=base64(RSA_PUB(urlencode(32位key))) + encrypt-key | POST /AnMjSjfe87/<uuid>, encrypt_version=1.0, encrypt_router=AnMjSjfe87, ECB body | 500 37B {"message":"解密异常","code":500} |
| 混合：encrypt_p=base64(RSA_PUB(base64(aesKey))) | 同上 | 500 37B 解密异常 |
| 缺 encrypt_p | 仅 encrypt_version + encrypt-key | 500 34B {"message":"Forbidden","code":500} |
| 白名单路径对照 | POST /AnMjSjfe87/policy/getVersion（信封或明文 body） | 500 59B {"code":500,"message":"该方法不支持POST请求方法"} —— 该精确路径整条跳过信封过滤器，POST 落到只支持 GET 的 handler，不能当作信封打通的证据 |

## 判据
- 426 = 未进入解密分支（缺 encrypt_p）；500「解密异常」= 进入 decrypt 分支但密钥/算法不合；500「Forbidden」= encrypt_p 缺失但带了部分加密头。
- 只有回包为长度 %128==0 的 base64 且能被 api_private.pem 分块 PKCS1_v1_5 解出 JSON（再做 urldecode）才算信封打通；两种 500 都不算。

## 关键纠正
- APK 的 api_public.pem 与 api_private.pem 是两对不同模数的 1024-bit 密钥（公钥封请求、私钥解响应），不能互相验证。
- 限流是共享的：约一次快速连发即 429 {"message":"访问频率超限，请稍后再试"}，冷却 ~95s 才恢复；与其它 worker 并发时单发间隔建议 ≥30-60s。

## 横向线索
- /api 前缀不在 Spring Cloud Gateway 的信封过滤器前缀集合内（GET/POST 都直达应用路由器，回 43B「未找到该资源」而非 426/解密异常）。若将来通过 rewrite/路径别名让业务 handler 出现在 /api 下，即成为免信封通道，值得优先验证。