# bitbase 令牌验签不可绕过（负面情报）

## 令牌形态
- 三段 JWT/RS256；AT header 恰为 `{"alg":"RS256"}`，payload：sub/tokenId/deviceCode/accountLevel/userName/userId/userCode/accountId/scope/exp/device
- 客户端不解析令牌：Dart `http_request.dart` 仅 `Authorization: Bearer ${token}`；全量 Dart/JS 产物无 JWT 解码

## 已证否的伪造族（全部 401，与无 token 同形）
- alg=none（空签名 / 保留原签名 / 无 typ）、两段去签名
- HS256：空 key、secret、bitbase、`/uaapi/uaa/authorize/passwd/publicKey` 返回的 1024bit 公钥 PEM 与裸 DER、`/uaapi/uaa/authorize/token/qr` 返回的 2048bit 私钥 PEM
- kid 路径穿越（../../../../../../dev/null、../../../etc/passwd）
- jku/x5u 指向 127.0.0.1:1、黑洞 10.255.255.1:81（无取回时延差）
- exp=0 / 缺 exp / exp 过去 / iat 未来、userId 字符串/数组、重复 alg 键、alg=rs256 小写、b64:false+crit

## 关键判据（可复用）
把有效 token 的 payload 只做 **JSON 键序重排**或加空格、保留原 signature → 立即 401。说明服务端对 payload 原文做 RS256 验签（不是只查 tokenId 注册表）。header 不参与签名（RT 去掉 typ/重排 header 键仍 200），加 kid/jku 即 401，但 alg 严格限制为 RS256，无绕过。

## 通道
- /uaapi：`Authorization: Bearer` 与自定义头 `token` 均认且强校验；X-Token/xt-token/Cookie token= 均 401
- /fapi：只认 `Authorization: Bearer`（token 头即使有效也 401）

## 正基线端点
/uaapi/user/user/v2/getDesensitizedUserInfo、/fapi/user/v2/balance/bills、/fapi/user/v1/position/list/active、/sapi/v4/wallet/withdraw/addresses、POST /sapi/v4/order/order