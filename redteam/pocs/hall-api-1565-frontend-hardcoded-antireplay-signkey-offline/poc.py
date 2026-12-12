# 前端硬编码反重放签名密钥 → sign 头可离线任意伪造（siteCode 1565 实例）

## 0. 一句话结论

`/hall/api` 每个 XHR 携带的「反重放」头族里，`sign` 的**全部**材料（密钥、IV、算法、padding、明文拼接、输出编码）逐字写死在站点自有、无需登录即可下载的前端 bundle 中。
⇒ 任何第三方可离线为任意请求实时生成合法 sign；同一 `(timestamp, nonce)` 恒得同一 sign，秒级窗口内天然可重放。
⇒ 该防护层**不构成信任边界**（等价于不存在），但**不等于**任何业务门被绕过。

## 1. 逐字原文（bundle_index-DLNOm8Kv.js，121701B，2026-11 构建）

### 1.1 签名函数 ts()
```js
function ts(t){const e="<16字节密钥字面量>",n=Pt.parse("5421698523412578");return He.encrypt(t,Pt.parse(e),{iv:n,padding:kn}).toString()}
```
- `e` 长度恰 16 字节 ⇒ AES-128 密钥（对称密钥，前后端共用）
- `n` = 固定 IV 常量 `5421698523412578`（非随机、全局复用）
- `padding=kn`，`kn` 由 `import{... b as kn}from"./crypto-CJRxg2fs.js"` 映射到 crypto chunk 的 `b.pad.ZeroPadding`
- `.toString()` = CryptoJS 默认 base64（裸 base64，非 hex、非 url-safe）

### 1.2 头装配 Ia()
```js
function Ia(t){const e=(+new Date).toString().substring(0,10),n=xe(),o={...Sa.getOptions(),
  "X-Request-Id":n,"X-Custom-Referer":window.location.href,domain:window.location.host,
  clienttimezone:Ca(),deviceModel:ea(),nonce:n,timestamp:e,siteCode:$().siteConfigData.siteCode,
  sign:ts(e+n),devicetype:Ze()?"3":"4",platformtype:"3"};return t.isCrypto&&(o.token=Jo),o}
```
三个关键事实：
1. **明文 = `timestamp + nonce`**，顺序固定、无分隔符；
2. **nonce 与 `X-Request-Id` 是同一个变量**（两字段恒相等）⇒ 熵源被合并，可预测面扩大；
3. `timestamp` 由 `(+new Date).toString().substring(0,10)` 取**秒级 10 位**、剥掉毫秒 ⇒ 同一秒内 sign 可重放。

### 1.3 ZeroPadding 的真实语义（不要写成 PKCS7）
```js
b.pad.ZeroPadding={pad:function(u,E){var g=E*4;u.clamp();u.sigBytes+=g-(u.sigBytes%g||g)},
                   unpad:function(u){/* 尾部去 0 */}}
```
`u.sigBytes%g || g`：当已对齐时取 `g`，`g-g=0` ⇒ **不追加整块**。CryptoJS `Pkcs7` 在同一 chunk 内也存在，但 `ts()` 未引用它。

### 1.4 熵源回退分支（低熵）
```js
xe(){try{return window.crypto.randomUUID()}catch(t){return"xxxxxxxx-xxxx-4xxx-yxxx-xxxxxxxxxxxx"
  .replace(/[xy]/g,/* Math.random 实现 */)}}
```

## 2. 离线复算（可逐字复现，零发包）

```bash
pip install pycryptodome
# 自动从 bundle 提取 key/IV 并复算
python3 sign_forge_1565.py --bundle bundle_index-DLNOm8Kv.js \
        --time 1794406000 --nonce 11111111-2222-3333-4444-555555555555
# 期望：输出一行 "sign=<64 字符裸 base64> len=64 idempotent=True"
# 本次实测：46B 明文经 ZeroPadding 到 48B ⇒ 48B 密文 ⇒ 64 字符 base64，前缀 Xekcl2kDHLUxzutX0
```

等价的 pycryptodome 最小实现（46B 明文 → ZeroPadding 到 48B → 64 字符 base64）：
```python
import base64
from Crypto.Cipher import AES
KEY = b"<bundle 里 ts() 的 16 字节字面量>"   # 现取，勿抄历史值
IV  = b"5421698523412578"
raw = (ts + nonce).encode()
raw += b"\x00" * (16 - (len(raw) % 16 or 16))     # ZeroPadding: 已对齐不补块
sign = base64.b64encode(AES.new(KEY, AES.MODE_CBC, IV).encrypt(raw)).decode()
```

## 3. 判据

| 观察 | 结论 |
|---|---|
| `ts()` 内含 16 字节字符串字面量 + `parse("<16位>")` + `padding:kn` | 签名材料在前端公开资源中（材料齐全） |
| `Ia()` 中 `nonce` 与 `"X-Request-Id"` 同变量、`timestamp` 为 `substring(0,10)` | nonce 复用 + 秒级重放窗口 |
| 本地复算输出 64 字符裸 base64 且同 (ts,nonce) 幂等 | 任意请求可离线自签，无需登录、无需与目标交互 |
| （可选）投递后与「不带 sign / 错 sign」的响应同档 | 该叶根本不校验 sign —— 比本条更强的结论，另立条目 |

## 4. 影响与边界（严格不放大）

**成立**：反重放头的密钥材料完全公开、sign 可离线伪造、nonce 熵源与 X-Request-Id 合并、秒级时间窗可重放 ⇒ 该防护层不可作为信任边界；所有依赖该头族门控的写面（finance/certify 的 `cashV3`、`payBindCardV2`、`bindWithdrawAccount`、`receiveBonus`、`sendCashApi` 等）少一道服务端屏障。

**不成立 / 未做**：
- 不构成数据读取、不构成资金动作；真正的业务门（身份门、参数门、余额门、提现口令门）仍在服务端。
- 本次**未投递**该 sign 到任何叶（纯静态、零 HTTP），故**不得**声称「服务端接受了离线生成的 sign」。
- 定 `low` 的依据是「防护失效 + 密钥泄露」，不是「已绕过某门」。

## 5. 证伪条件（满足任一即需重判）

1. 服务端校验用的密钥与该字面量不同（该值算出的 sign 在任一叶被明确判为签名错误）⇒ 降级为「仅客户端常量泄露」；
2. sign 明文还混入服务端下发的一次性 salt ⇒ 反重放仍成立，本条影响面收窄；
3. padding 实为 PKCS7（复算值与真实浏览器抓包的 sign 不一致）⇒ 算法口径需订正，结论（材料公开）不变。

## 6. 复现产物

- 静态件：`/root/artex/data/tasks/154/verify764/bundle_index-DLNOm8Kv.js`（121719B 落盘）、`bundle_crypto-CJRxg2fs.js`（19518B）
- 复算脚本：`/root/artex/data/sessions/conv-5196/sign_forge_1565.py`（自动从 bundle 正则提 key/IV）
- 溯源：task#154 / finding_id=2013（finding_checks.verdict=verified，findings.status=confirmed），2026-11-11 14:35 UTC，纯静态读取，动态 0 发