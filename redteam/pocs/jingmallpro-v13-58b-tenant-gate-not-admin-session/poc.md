## 结论
- 58B/56B 与 admin 会话无关，是「X-Forwarded-Host 对应的域名/租户未授权」。
- 同一 58B host 上 merchantApi、shopApi 同样被拦（56B，code=0），说明门在所有应用模块之前。
- 门只采信 X-Forwarded-Host（Host 头无影响，无 XFH 时退回 Host）；白名单值大小写不敏感，但带尾点 `f.sdyck.com.` 或带端口 `f.sdyck.com:443` 即落 58B → 精确匹配、不去点不去端口。
- 完整分层（XFH=f.sdyck.com 实测）：租户门(XFH) → adminApi 后台路径门 85B「请使用正确的后台路径访问」（SystemAdmin/list、manage.User/list 等）→ admin 会话；auth/login 与 auth/checkSafeMode 在路径门之前可达（login 空 body=81B「用户名或密码不能为空」；checkSafeMode={"username":"admin"} 匿名回 69B data.safe_mode=1）。
- 注意：auth/logout 匿名成功体也是 58B（{"code":200,...}），与授权门 58B 等长，**不能凭字节数判门，要看 code/msg**。

## 已证否的会话伪造形态（在 58B host 上全部无效）
1. Cookie：PHPSESSID 32hex / 32HEX / 32alnum / 空 / "1" / 多 cookie / remember 变体；
2. 先 `POST /merchantApi/common/captchaStart` 在授权 host 建立真实服务端会话，再把同一 PHPSESSID 带到 58B host（会话无法送达，因为该 host 上连 captchaStart 本身都 56B）；
3. 头：Token / Admin-Token / Authorization: Bearer / X-Token / Admin-Session；
4. body/query：token、admin_token、session_id、user_id=1、admin_id=1。

## 复用建议
后续不要再派「在 admin.* 子域 XFH 上伪造 admin 会话」类意图。若要在 v13 上打会话，正确落点是授权 host 的 85B 路径门之后（历史 #62576 亦为阴性），或 v13 的 admin 登录口（锁桶键=CF-Connecting-IP，每桶 5 发）。