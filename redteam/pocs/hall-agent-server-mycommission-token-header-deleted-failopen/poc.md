# agent-server /agent/promote/reportPc/myCommission：token 头删掉就放行

## 1. 前置
- 零账号 / 零 Cookie。
- 一枚**游客 token** 仅作解密种子（`POST /hall/api/gohal/getSysInfo` body `{}` → `data.token`）。
- 信封：`k1 = md5(token + md5(token))[2:18]`；`AES-128-CBC / ZeroPadding`，`IV = 5421698523412578`；
  `x-data-mode: chipher`，body = base64(密文)。
- `curl -sk --noproxy '*'` 直连（走平台代理该族站点常 TLS 断）。

## 2. 请求（关键是 token 头整字段删除）
```http
POST /hall/api/agent/promote/reportPc/myCommission HTTP/1.1
Host: <api_domain>
Content-Type: text/plain
siteCode: <sc>
currency: CNY
language: zh
platformType: 5
domain: <main_host>
x-version: <前端版本>
x-data-mode: chipher

<base64(AES128CBC_ZeroPad("{}", k1, IV))>
```
注意：
- **不要**带 `token` 头（整字段删除），也不要填空串/随机值；
- `currency` / `siteCode` / `domain` 头必须齐，缺项会退化成 410099 或 9110。

## 3. 判据
| 观测 | 含义 |
|---|---|
| 200 + `X-Env-Go-Biz-Agent-Server` + 解密后 `code:1` + 真实佣金数据 | ★ 认证前置缺失，业务层直接放行 |
| 200 + `code:410099` | 被鉴权拦下（填了假 token 会这样），本条不成立 |
| 200 + `code:9110` / `41000` | 缺 currency 头或租户不存在（见 kb#cocos…tenant oracle 条） |
| 404 Route Not Found | 打错前缀/打到了前端域，换同后端 api_domain |

判据只看**业务码 + 是否解密出真实字段**，不看 HTTP 状态码（该族几乎恒 200）。

## 4. 常见失败原因
1. 填了随机假 token 而不是删掉 → 410099 假阴性（这是最常见的误判）。
2. 用错 k1 口径（`md5(token+md5(token))`，注意取 `[2:18]` 16 字节）。
3. Padding 用了 PKCS7（该族 `chipher` 是 ZeroPadding，`json_cipher` 才是 PKCS7）。
4. body 没 base64，或 Content-Type 用了 application/json。
5. 走代理 → TLS 断/改写。

## 5. 影响与边界
- 成立：佣金业务数据在**无任何身份**的情况下可读；说明该 action 未挂鉴权中间件，且鉴权是「有 token 才校验」的 fail-open 形态。
- 未证明：不能写、不能改佣金比例、不能提现；不要把「读」夸大成「可篡改资金」。
- 同族参照：kb#723（`agent/promote/config/*` GET 零凭据全读）、kb#532（`createAccountV2`/`extract` 零凭据直达）。