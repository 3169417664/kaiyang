# 登录响应 DTO 回吐口令哈希（bcrypt）

## 1. 前置
- 一个**自己的**合法账号（注册即可获得，见 signup 条目）。无需他人凭据。
- 头：`Content-Type: application/json` + `Origin`/`Referer` + 桌面 UA；`curl -sk --noproxy '*'`。

## 2. 请求
```bash
curl -sk --noproxy '*' -X POST 'https://api.betterwin.com/api/v1/user/login' \
  -H 'Content-Type: application/json' \
  -H 'Origin: https://www.betterwin.com' -H 'Referer: https://www.betterwin.com/' \
  -d '{"loginInput":"<email 或 username>","password":"<明文口令>"}'
```

## 3. 判据
- HTTP 200，响应 `data.result` 内除 `accessToken/sessionId` 外，还带 **`encryptedPassword`**，值为 bcrypt 形态：`$2b$10$` + 53 字符（`$2b$<cost>$<22位salt><31位hash>`）；
- 该字段与数据库列同名（`encryptedPassword`），说明是把持久层实体**直接序列化**进响应，而非投影成 DTO；
- 同响应亦可对照 signup / user-detail 是否同样回吐（若同样存在，说明是全局序列化策略问题，影响面扩大）。

## 4. 风险与边界
- 成立：口令哈希外泄给**认证成功者**（low）——单条泄露本身不足以还原口令，但：① 同库横向（SQL 注入/备份泄露）可直接拿到可离线爆破的 bcrypt 材料；② 用户在不同站点复用同一口令时，成本 10 的 bcrypt 在现代 GPU 上可对弱口令字典在小时级命中；③ 泄露 cost 与 salt，便于评估全站口令强度，也便于针对弱口令用户做定向喷洒（先离线命中再登录）。
- 未成立：不能仅凭该字段登录他人账号（仍需明文口令）。

## 5. 常见失败原因
| 现象 | 原因 |
|---|---|
| 401 / 70106 | 账号或口令错；邮箱大小写不敏感，注意别用大小写变体当新账号 |
| 403 CF 挑战 | 缺 Origin/Referer |
| 字段不在 `data.result` 而在 `data` | 版本差异，先 `-o resp.json` 再 `jq '..|objects|select(has("encryptedPassword"))'` 全树搜 |