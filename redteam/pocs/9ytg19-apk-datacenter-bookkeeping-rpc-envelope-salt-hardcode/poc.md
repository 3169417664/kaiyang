# 9Y.COM APK 内硬编码 data-center 记账 RPC 信封盐：可 100% 离线构造记账信封

## 一、适用范围与前提

- 官方 Android 客户端（包名 `com.u9y.mmlv`，`version.json=6.0.59`）或同源 H5 bundle。
- **纯离线**：只需 APK / 前端 JS，无需任何账号、不发任何网络请求即可提取。
- 同一份构建的 JS 同时随 APK 与 Web bundle 外发 ⇒ 无法靠"改客户端"规避。

## 二、密钥落点（都在打包的 Web 资源里，明文常量）

文件形态：`assets/public/assets/<hash>.js`（本构建 `BIsHA7Im.js`，788,546 B）。

### 2.1 data-center 记账 RPC 信封盐（4 处硬编码）

```js
function js(e, t) {
  let n = "jcEG8w4dACXaHEw73XHTm86E41a3Ws0BmTzx1RPm";
  "" !== n.trim() && (n = `_${n}`);
  const o = CryptoJS.enc.Utf8.parse(CryptoJS.MD5(`${t}${n}`).toString());
  return CryptoJS.AES.encrypt(JSON.stringify(e), o, {
    mode: CryptoJS.mode.ECB,
    padding: CryptoJS.pad.Pkcs7
  }).toString();
}
function Ms(e, t) {
  return CryptoJS.HmacSHA256(e, t).toString(CryptoJS.enc.Hex);
}
```

两个调用点（逐字复刻）：

```js
a = "jcEG8w4dACXaHEw73XHTm86E41a3Ws0BmTzx1RPm".replace("_", ""),
s = js(r, o), i = Ms(s, a),
l = { user_id: o, data: s, sign: i }

d = "jcEG8w4dACXaHEw73XHTm86E41a3Ws0BmTzx1RPm".replace("_", ""),
m = js(p, c),
g = { cmd_user_id: c, data: m, sign: Ms(m, d), action: ..., service: ... }
```

## 三、可离线复现的公式

```
salt   = "jcEG8w4dACXaHEw73XHTm86E41a3Ws0BmTzx1RPm"     # 前端常量
n      = "_" + salt                                     # js() 内部拼接
key    = UTF8(MD5(uid + n).hex)          # 16 字节 ASCII hex 串作为 AES key
data   = base64( AES-256-ECB( PKCS7( JSON.stringify(payload) ), key ) )
sign   = HMAC-SHA256(data, salt.replace("_",""))        # 即 salt 本身
信封   = { user_id | cmd_user_id: uid, data: data, sign: sign, action/service: ... }
```

注意：`js()` 里给 MD5 结果再取 `.toString()` 得到的是 32 字符 hex 字符串，**不是** 16 字节裸摘要；
CryptoJS 会把它当 UTF8 字节用（32 字节）⇒ 恰好满足 AES-256 的 32 字节 key 长度。

## 四、复现命令（纯静态，零网络）

```bash
# 1) 解包，定位承载 JS
unzip -o target.apk -d out/
JS=out/assets/public/assets/BIsHA7Im.js

# 2) 命中盐（本构建 4 处：定义 + 2 调用点 + 声明）
unzip -p target.apk assets/public/assets/BIsHA7Im.js \
  | grep -o 'jcEG8w4dACXaHEw73XHTm86E41a3Ws0BmTzx1RPm' | wc -l      # → 4

# 3) 取出完整的加密/签名公式，确认 key 派生与签名算法
unzip -p target.apk assets/public/assets/BIsHA7Im.js \
  | grep -oE 'function js\(e,t\)\{.{0,400}'

# 4) 排除"另有原生实现"
unzip -l target.apk | grep -c '\.so$'    # → 0（lib/ 目录 0 条）
```

## 五、判据

1. `grep -c` 盐常量 ≥1，且命中的上下文包含 `CryptoJS.mode.ECB` 与 `HmacSHA256`。
2. 能用公式独立实现对已知明文算出与前端一致的 `data`，并用同盐复算 `sign` 成功。
3. APK 内 `lib/` 与 `.so` 为 0 ⇒ 密钥只存在于 JS 层（不存在"另有原生实现"的可能）。

## 六、有效性佐证（同任务既有实测，非本条新增探测）

- 同一 bundle 内的 **localStorage 口令** `djmJEi7PYFSqvuMA0GHdcVwr`
  已被实测证明确能解开线上真实会话浏览器中的 `localStorage.token`
  → 解出 `0a011b...8269`，用其请求 `GET /api/platform/user/profile/v2.0/info`
  返回 `HTTP 200 / 1516B / code:200`，`id=963090`，`user_login=qa170142156`。
  （该口令的完整用法与脚本另见 kb#766，本条不复述。）
- 用本条的盐构造的 AES-256-ECB 信封 + HmacSHA256 签名在真 token 下打通
  `/15 getTime`、`/2 user.info`、`/14 getcoins`（均 `code:200` 且业务 payload 可离线解开）；
  `/6 /7 /8` 到达命令分发层。

## 七、影响边界（不夸大，定 low 的依据）

- **已确证**：APK 静态可提取该盐；信封可 100% 离线构造并被服务端接受（在真实会话下）。
- **未确证**：不存在"仅凭 APK 不登录就伪造入金"的链路。
  两枚密钥都只是**传输层封装 / 本地存储封装**；服务端仍做 token 有效性校验 + `fromUid` 强绑定
  （改 `fromUid` 会返回「user_id异常!与token解析的userId不匹配」）。
- 因此本条降低的是「拿到会话密文或抓包后离线还原」与「信封离线伪造」的门槛，
  **不是**一条免登录入金通道。

## 八、与 kb#766 的分工（勿混）

| 条目 | 覆盖 |
|---|---|
| kb#766 | localStorage 全局 AES **口令** → 离线解密 token/tenant/userInfo（CryptoJS 默认 OpenSSL salted 格式，EVP_BytesToKey-MD5 / AES-256-CBC） |
| **本条** | data-center 记账 RPC **信封盐** → 离线构造 AES-256-ECB 密文 + HmacSHA256 签名（algorithm 完全不同，利用点不同） |

两条共用同一 APK/bundle，但公式、算法、影响面互不重叠，属独立缺陷面。

## 九、失败时的常见原因

1. `grep` 命中 0：JS 是分包/懒加载，先 `unzip -l` 列出全部 `assets/**/*.js` 再逐个 grep，
   或直接在 `.hbc` / 主 bundle 里搜盐片段（如 `jcEG8w`）。
2. 解出的信封服务端不认：key 派生写错最常见——必须是 **hex 字符串的 UTF8 字节**（32 字节），
   不是 16 字节裸 digest；也不是 `MD5(uid)` 单参形式。
3. `sign` 校验失败：签名 key 是 `salt.replace("_","")`（盐本身不含下划线，`replace` 是空操作）；
   签的是 **base64 后的 data 字符串**，不是明文 JSON。
4. 只改了 `user_id` 就被拒：服务端有 token↔uid 强绑定，这属于预期，不是本条结论失效。

## 十、修复建议

把 localStorage 口令与 data-center 盐迁到服务端下发的一次性会话密钥，
并对 APK/bundle 做密钥轮换（当前两常量在所有构建与租户间通用）。