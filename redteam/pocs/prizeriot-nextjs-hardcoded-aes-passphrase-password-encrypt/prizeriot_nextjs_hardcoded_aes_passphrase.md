# prizeriot.com 玩家端 Next.js 硬编码 AES 口令加密密钥

## 一句话
玩家端 Next.js bundle 的 webpack module **58782** 是一个全局口令加密函数，passphrase 以 64 位 hex 常量硬编码；setting / reset-password / store 三个页面共用。

## 前置条件
- 目标为 Next.js 站点，静态 chunk 匿名可读（本例即如此，走 CDN 无鉴权）。
- 不需要任何账号、Cookie、token。

## 复现步骤

### 1) 拿 buildId / 路由清单
```bash
curl -sk --noproxy '*' https://prizeriot.com/_next/static/<buildId>/_buildManifest.js -o bm.js
# 从中读 /setting、/reset-password、/store 三个路由的 chunk 文件名
grep -oE '"/?(setting|store|reset-password)"[^,]*' bm.js
```

### 2) 下载 chunk
```bash
curl -sk --noproxy '*' \
  https://prizeriot.com/_next/static/chunks/pages/reset-password-3019840a19cb3228.js -o rp.js
```

### 3) 提取口令常量
```bash
grep -oE 'AES\.encrypt\(e,"[0-9a-f]{64}"' rp.js
# 命中：
# AES.encrypt(e,"e3709d70507c4f7195db773b7b0b216e6cb1000a2661cd934b6511e3e40c718c"
```

原始片段（module 58782）：
```js
58782:(e,s,t)=>{...let n=e=>e?r().AES.encrypt(e,"e3709d70507c4f7195db773b7b0b216e6cb1000a2661cd934b6511e3e40c718c").toString():e}
```

### 4) 交叉确认是"全局"而非单页
同一 module 58782 + 同一常量出现在：
- `chunks/pages/setting-54fa515616f34e15.js`
- `chunks/pages/store-ac2ec2a8c3a6ce58.js`
- `chunks/6199-45417bd69e257e93.js`（commons，真正被复用的那份）

```bash
for f in *.js; do grep -l 'e3709d70507c4f7195db773b7b0b216e6cb1000a2661cd934b6511e3e40c718c' "$f"; done
```

## 判据（怎么确认提取的是加密口令而非噪声）
1. 常量恰好 64 位 hex，且作为 `CryptoJS.AES.encrypt(msg, <常量>)` 的第二个参数出现——CryptoJS 的第二参数是 passphrase。
2. 同一 module id / 同一常量在多个业务 chunk 重复出现，说明它是集中式工具函数。
3. 调用点输入来自表单的 `password` 字段（setting / reset-password / store），即"提交前加密"。

## 算法坑位（复用者最常错的地方）
`CryptoJS.AES.encrypt(msg, "字符串")` 不是"用字符串当 32 字节 key"，而是 **OpenSSL 兼容 KDF**：
- salt：随机 8 字节，随密文一起走；
- key/iv：`EVP_BytesToKey(passphrase, salt, MD5, 1 轮)` 派生 48 字节（32 key + 16 iv）；
- 输出：base64，明文前缀 `Salted__`（base64 以 `U2FsdGVkX1` 开头）。

→ 解密必须先从密文 base64 里切出 `Salted__` 后的 8 字节 salt，再派生；把常量直接当 AES key 用会稳定失败。

## 影响与边界（不要写大）
- **仅为凭据面信息泄露（low）**：前端混淆层失效，任何匿名者都能还原"password 字段是怎么被加密的"，并可离线解密自己截获的密文。
- 不改写服务端校验，**不构成认证绕过、不构成越权**。
- 是否可用于伪造/重放，取决于服务端是否只校验该密文且不校验其它上下文（本例未证实，不要臆断）。
- 对出金链路的价值：只能用于还原前端请求格式（配合已有会话时构造合法密文 body），单独无资金面影响。

## 失败时的常见原因
| 现象 | 原因 | 处理 |
|---|---|---|
| 404 | buildId / chunk hash 随构建变化 | 从 `_buildManifest.js` 或 `pages/_app-*.js` 动态取，别写死 |
| 403 / 连接被拒 | 走了本地/系统代理被 CDN 拦 | 加 `--noproxy '*'` 直连 |
| grep 不到 `AES.encrypt(e,"..."` | 密钥在 commons chunk，不在页面 chunk | 全量下载 chunks 后按 64 位 hex 正则扫 |
| 解密报 padding error | 把 passphrase 当裸 key，漏了 salt/KDF | 按 OpenSSL KDF 实现，或改用 crypto-js 原生 `AES.decrypt` |

## 产物
chunk 落盘目录：`data/tasks/55/i14167/web/chunks/`（rp.js、setting.js、store.js、6199.js 等）。
