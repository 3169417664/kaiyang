# 登录页 hidden 字段内联完整 RSA 私钥（前端「加密登录」形同虚设）

实例：https://affiliate.12bangkok.com/en/Home（ASP.NET Core，server: Byte-nginx）
来源：task#241 / finding_id=3330（verified / confirmed / high）

## 1. 现象

登录页 HTML 里：
```html
<input id="PublicKey" name="PublicKey" type="hidden"
       value="LS0tLS1CRUdJTiBSU0EgUFJJVkFURSBLRVktLS0tLQ0K..." />
```
字段名叫 PublicKey，**内容是 base64 后的完整 RSA 私钥 PEM**。

`base64 -d` 后 1704 字符：
```
-----BEGIN RSA PRIVATE KEY-----
...
-----END RSA PRIVATE KEY-----
```
`openssl rsa -check` → `RSA key ok`；`-text` → `Private-Key: (2048 bit, 2 primes)`。

## 2. 前端怎么用它（功能上「看起来正常」）

`/www/build/js/pages/login.js`（10275B）：
```js
publicKey = AuthHelper.base64DecodeUnicode($("#PublicKey").val());
var queryString = 'u=' + encodeURIComponent(username.trim())
                + '&p=' + encodeURIComponent(password)
                + '&t=' + timeStamp;
var encryptedQueryString = AuthHelper.encrypt(queryString, publicKey);   // JSEncrypt
$.ajax({ type:"POST", url: Site.resolveRelativeLangUrl("Auth/SignIn"),
  data:{ __RequestVerificationToken: token,
         LoginInfo: encodeURIComponent(encryptedQueryString),
         ValidationKey: validation } });
```
JSEncrypt 只用 PEM 里的**公钥部分**加密，所以前端照常工作 —— 但私钥已经全网公开。

## 3. 判据链（缺一步就别下结论）

| # | 判据 | 期望 |
|---|---|---|
| 1 | 隐藏字段内容 base64 -d | 以 `-----BEGIN RSA PRIVATE KEY-----` 开头 |
| 2 | `openssl rsa -check -noout` | `RSA key ok`（非占位/随机串） |
| 3 | `openssl rsa -text -noout` | `Private-Key: (2048 bit, 2 primes)` |
| 4 | 两个不同页面取同字段的 md5 | **相同**（全站静态常量）；同时 `__RequestVerificationToken` 应不同（排除整页缓存） |
| 5 | 登录 JS | `encrypt(queryString, publicKey)` → POST `Auth/SignIn`，字段 `LoginInfo` |

## 4. 影响

- **可解密**：抓到任意 LoginInfo 密文（代理/日志/浏览器插件）都能还原明文账号+口令+时间戳。
- **可伪造**：不存在只有服务端知道的秘密，攻击者可自行构造合法 `LoginInfo` 绕过「加密」这层（是否还能登录取决于账号口令本身）。
- **密钥材料泄露**：2048 位私钥在公网静态页面长期暴露；若同一密钥被复用于签名、会话、支付回调校验，风险直接升级。
- 该「加密」不提供机密性，也不提供防篡改（密文可任意重造）。

## 5. 边界与失败原因

- 若字段里是 `BEGIN PUBLIC KEY` / `BEGIN RSA PUBLIC KEY` → **不是**本漏洞，只是常规前端加密。
- 若每会话重新生成该字段（md5 变化）→ 仅当次会话泄露，定级应下调。
- 若私钥被 openssl 判 invalid → 多半是把占位串/打码后的字符串当成了真 key。
- 页面若还有验证码（本例 4 位纯数字、ddddocr 稳定识别），说明口令验证侧另有防护，但**不影响**本漏洞成立。

## 6. 修复

- 前端加密只下发公钥；私钥永不离开服务端。
- 更好的做法：走 TLS + 服务端侧的 challenge/response（或直接放弃前端 RSA 加密，改用 HSTS+证书固定）。
- 立即轮换已泄露的密钥对，并排查该 key 是否被复用于其它用途。