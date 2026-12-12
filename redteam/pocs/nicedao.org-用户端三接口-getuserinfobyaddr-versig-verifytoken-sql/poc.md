# nicedao.org 注入面探测定论（阴性）

## 目标
- GET https://nicedao.org/api/getUserInfoByAddr?address=<40hex>
- POST https://nicedao.org/api/versig  (message, signature)
- GET https://nicedao.org/api/verifyToken  (Authorization: Bearer <JWT>)

## 基线
- address=9db8bf1a01582d999ccddfa92e95c395fb74350c → 200 273B {"code":20,...,"DownlineCount":25605}
- 空/缺参 → 200 61B {"code":50,"message":"参数错误"}
- 合法 40-hex 但不存在的地址 → 同样 61B code=50（格式错与不存在同码，无报错外泄）

## 已试载荷（全部阴性，均返回同一条 61B code=50）
- 单引号 '、`' -- `、`' OR '1'='1`、`' AND '1'='2`、`' UNION SELECT 1-- -`
- 39/41 位 hex、尾随空格、`#`、反斜杠、%00、`||x`（此条被 CF 403 拦）
- 双重编码 %2527、overlong UTF-8 %c0%a7、0x 前缀+引号
- 恰好 40 字符：40×引号、40×'z'、UNION 填充、40×反引号
- HPP：address=payload&address=real / 反序（只有第一个生效）
- 位置变换：POST form、JSON body（回 code=30 不支持 json）、header address、路径段（404）

## 其他两面
- versig：随机 65B 签名可换 JWT（已知漏洞）；message 塞 SQL/`pg_sleep`/`SLEEP(5)` 仍 code=20 无延迟；signature 非 65B hex → code=50
- verifyToken：有效 JWT（即使 username 是未注册地址）→ code=20 data=username；畸形 token → 1004/1005；空 Bearer → 可复现 502（后端 panic）

## 结论
三面均无 SQL/ORM 注入分叉，唯一可打的是既有问题（versig 无 nonce、getUserInfoByAddr 免鉴权读任意用户）。