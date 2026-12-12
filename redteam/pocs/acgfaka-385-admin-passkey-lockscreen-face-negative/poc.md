## 结论：后台 passkey / 锁屏解锁面为阴性，不要重复投入

### 源码事实（app/Controller/Admin/Api/Authentication.php）
- `passkeyOptions(): array` 是**零入参**方法，只调 `ManageWebauthnService::loginOptions()`；后者硬编码 `'allowCredentials' => []`，challenge 为服务端 `random_bytes(32)`。⇒ **不能用于邮箱/账号存在性枚举**（不接收 email/username，不查 Manage 表）。
- `passkeyLogin()` 的 challenge 来自**服务端 Session**（KEY=`webauthn.login`，TTL 300s，读出即删）；`WebAuthn::verifyClientData()` 校验 type=='webauthn.get' + challenge 非空且 hash_equals + origin（host==rpId 且 https）；`verifyAssertionResult()` 校验 rpIdHash、UP 标志、openssl_verify 签名、signCount 递增。⇒ 自造 assertion 无法通过。
- `lockStatus / ping / unlockPassword / unlockPasskeyOptions / unlockPasskey` 全部走私有 `lockedSession()`：读 `$_COOKIE[MANAGE_USER]` → `ManageSessionManager::authenticate($cookie,false)`（base64 JWT + HS256(manage.password) + sid 43位 + ManageSession 表未撤销/未过期）。⇒ 会话门在方法内部手动补上，并非匿名可达。
- `unlockPassword` 无图形验证码，仅 `Throttle adminunlock:{mid} 10次/600s`（**按 mid 不按 IP**）；但前提是先有有效后台会话。

### 实测（8 发，串行 ≥5s，直连源站 IP + Host 头 + 同域 Referer）
| # | 请求 | 响应 |
|---|---|---|
| a | POST passkeyOptions `{}` | 200 / 184B / allowCredentials=[] |
| b | POST passkeyOptions `{"email":"admin@...","username":"admin@..."}` | 200 / 184B，归一化 challenge 后**完全相同** |
| c | POST lockStatus `{}` | 200 / 52B「会话不存在，请重新登录」 |
| d | POST ping `{}` | 200 / 52B 同上 |
| e | POST unlockPassword `{"password":"x"}` | 200 / 52B 同上 |
| f | POST unlockPasskeyOptions `{}` | 200 / 52B 同上 |
| g | POST nosuchaction `{}`（路由层对照） | 404 / 13154B HTML |
| h | POST passkeyLogin（JSON 四要素） | 200 / 46B「通行密钥数据不完整」 |

### 口径坑（比结论更有用）
`Kernel\Context\Request::post()` 只读 `$_POST`；JSON body 进独立的 `$this->json`。**Admin API 用 JSON 投递参数会被读成空**。若见「参数不完整/缺参」类回显，先复核 Content-Type 口径，不要误判接口无效。

### 上游变动线索
3.8.6 的 diff 在 `loginFail/failReason` 增加了 `WRONG_CREDENTIALS => Manage::where('email',$email)->exists() ? "password" : "not_found"` —— 即**3.8.6 才主动引入**登录账号枚举面。对着 3.8.6 实例可直接按此判据做枚举（未在活体 3.8.6 上实测）。