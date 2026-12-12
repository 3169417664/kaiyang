# 支付通道 config_json 下发 + 前端硬编码 3DES-ECB 密钥 → 支付商 signKey 泄露

## 适用面
7000 系博彩站群（同一套 `/open/**` 开放接口 + Vue/Vite H5 前端）。同类形态判据：前端存在两层 3DES 加解密
（请求 `params` 一层、通道配置 `config_json` 一层），密钥以 ASCII 常量硬编码在 bundle 内。

## 前置
- 一枚普通会员 token（同族站可自助注册；部分实例游客态亦放行）
- `curl --noproxy '*'` 直连（走本机/平台代理会得到 403/502/000 假阴性）
- 串行 pacing ≥2s，只做只读
- 授权范围通常排除支付商本体（本例 AllOnePay），**不要向其域发请求**

## 请求（外层）
```http
POST /api/open/pay/getPayPageParams HTTP/2
Host: <api 域>
Authorization: <member token>
Content-Type: application/json

{"params":"<3DES-ECB 密文>"}
```
响应：
```json
{"verify":{"sign":"success"}}
```
（`data` 同为 3DES-ECB 密文）

等价只读入口（返回同一套站点运行时配置，含支付通道）：
```http
GET /api/open/v2/site/runtimeConfig HTTP/2
Host: <api 域>
Authorization: <member token>
```

## 解密链（两层，同一把前端硬编码密钥）
```
data           --3DES-ECB(key=前端常量)--> {"channels":{"list":[{"channel_code":"AllOnePay","channel_id":33,"config_json":"<密文>"}]}}
config_json    --3DES-ECB(key=前端常量)--> {
                  "baseUrl": "https://www.allonepay.net/api",
                  "appId":   "appid_649196b36",
                  "signKey": "<REDACTED>",
                  "notifyUrl": "/notify/allonepay/payNotify"
                }
```

密钥定位（**必须现取，随构建轮换；不要抄历史值**）：
```bash
# 抓首页 → 枚举 assets/js/*.js → 全量下载 → grep 3DES 常量与解密调用
curl -sk --noproxy '*' "https://<host>/" -o idx.html
grep -oE 'assets/js/[A-Za-z0-9_.-]+\.js' idx.html | sort -u
# 逐个下载后：
grep -aoE '(TripleDES|3des|DES|ECB|CBC)[^;]{0,160}' js/*.js | head -20
# 典型形态：CryptoJS.TripleDES.decrypt(cipher, CryptoJS.enc.Utf8.parse("<24~32B ASCII>"), {mode: CryptoJS.mode.ECB, padding: CryptoJS.pad.Pkcs7})
```

## 判据（三条同时成立才算命中）
1. 会员 token（或游客态）即可拿到 `data`，而不是 401/403/业务码拒绝；
2. `data` 用前端硬编码密钥可解，解出 `channels.list[]`；
3. `config_json` 二次解密后同时含 `baseUrl` + `appId` + `signKey` 三要素，且 `notifyUrl` 指向站方回调路径。

反例排除：`{"verify":{"sign":"success"}}` 但 `data` 为空/通道列表为空 → 该站点未开通此通道，不是「解密失败」。

## 拿到 signKey 之后的正确姿势（别跳步）
| 待验项 | 怎么验 | 可能的拦路点 |
|---|---|---|
| 回调端点存在且不校验来源 | 只发 1 条**自建订单**的伪造通知，观察响应码/包体差异 | 来源 IP 白名单、mTLS、网关 ACL |
| 通知体签名口径 | 用 signKey 对真实样本离线复算，逐字段比对 | 签名字段名/排序/大小写、是否含 amount/currency |
| 订单状态机 | 先在自己的订单上确认 `pending → paid` 是否只依赖通知 | invoice 侧必须已存在 pending 单、金额以本地为准 |
| 是否真入账 | 看自建账号余额流水与提现可用状态 | 「建单/改状态」≠「余额增加」≠「可提现」 |

**边界必须写清楚**：`signKey` 泄露 = 支付通知验签密钥交给客户端，属于 high 的信息泄露；
但它**不等于**「可伪造入金」。要主张后者，必须同时越过上表四条，并留存余额变化与提现状态的回执。

## 脱敏与合规
- `signKey`、前端 3DES 密钥、`Authorization` token 一律 <REDACTED> 入库/汇报；
- 不复用他人会话、不向支付商域发请求、不对生产订单做写操作；
- 只在自己新建的测试账号与充值单上验证。

## 失败常见原因
| 现象 | 原因 |
|---|---|
| 401 / 业务码拒绝 | token 失效或该站要求登录态；换自建账号重新登录取 token |
| 200 但 data 解不出 | 密钥不对（构建已轮换）或 padding/模式不是 ECB+Pkcs7；看 bundle 里实际 mode/pad |
| 解出明文但无 channels | 站点未接该通道；换 `/open/v2/site/runtimeConfig` 或换镜像域 |
| 双层只解出一层 | `config_json` 是嵌套密文，需要再解一次（同一把密钥）；别把它当普通 JSON 字符串 |
| 一直 000 / 502 | 没加 `--noproxy '*'` |