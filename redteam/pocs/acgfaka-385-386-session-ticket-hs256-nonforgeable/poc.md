## 校验链（USER 侧，Manage 侧同构，仅 uid↔mid）

1. `base64_decode($cookie, true)` → 三段 JWT
2. `App\Util\JWT::getHead($token)` 只解析 header 取 `uid`（MANAGE 取 `mid`），`FILTER_VALIDATE_INT` + `min_range=1`
3. `User::query()->find($uid)` 必须存在且 `status === 1`（MANAGE 侧为 manage.status）
4. `JWT::decode($token, new Key((string)$user->password, 'HS256'))`
   - `empty($header->alg)` 抛异常
   - `!in_array($header->alg, supported_algs)` 抛异常 → `alg=none` 直接死
   - `constantTimeEquals($key->getAlgorithm(), $header->alg)` → RS→HS 混淆死
   - `$keyOrKeyArray instanceof Key` 时 `getKey()` 直接返回该对象 → `kid/jku/jwk` 全被忽略
   - `validateTimestamps` 只拦 `iat` 在未来（`exp` 由 claimsAreValid 管）
5. `claimsAreValid`：`sid` 匹配 `^[A-Za-z0-9_-]{43}$`、`uid/mid` 与选定行一致、`exp` 为数字且 > now
6. 会话表：`user_id + sha256(sid) + revoked_time IS NULL + expires_time > now`（USER 侧该查询有 try/catch fail-closed；MANAGE 侧无 try/catch）

## 密钥语义（作者注释自证）

`ManageSSO.php:90-96`：“会话 JWT 以密码哈希为签名密钥，哈希一变，其它设备上用旧哈希签发的 cookie 立即失效，故一并吊销。”

- 密钥来源唯一：`Str::hashPassword()` = `password_hash($pass, PASSWORD_BCRYPT)`，全树 password 列只有这一种写入路径（另 `Str::generatePassword()` 旧格式 `sha1(md5(md5·md5))` 仅登录校验/升级用）
- 无硬编码 SECRET、无 `.env` 密钥、无默认密钥可推
- `sid` 由 `random_bytes(32)` base64url 生成（≈256bit），库内只存 sha256，脱库也回推不出原文 ⇒ **不能只靠 sid 撞库伪造**

## 伪造前置的唯一形态

读到该 uid 的 `password` / `manage` 的 `password` 字段**原文**（bcrypt 串）→ 直接本地 `JWT::encode` 签出合法票据，再需一条对应 `sid` 的会话表行（除非能写库）。

## 其它旁证

- 全树（排除 vendor）`JWT::encode/decode/new Key` 仅 4 处，无第二签发信道、无 header/query 身份兜底；`Interceptor/UserSession.php:35` 无 cookie 直接 `kick()`
- 安装期无默认管理员：`Install.sql:358` 为 `__MANAGE_PASSWORD__` 占位符，由 `Install.php:262-268` 用安装者自设口令 `hashPassword` 替换；SQL 仅 `user_group` 有 INSERT
- 重哈希不 revoke（USER 侧）不构成缺陷：密钥即哈希，旧票据验签必然失败，仅设备列表不如实
- `passkey`(usernameless) 是第二条合法取得 `MANAGE_USER` 的信道（`Admin/Api/Authentication.php:141/172` → `issueForManage` → 同一 `JWT::encode`），不改伪造判据；其断言校验才是“绕口令拿管理会话”的可测点
- 后台 CSRF token = `sha256(MANAGE_USER cookie 原文)`（`Config.php:589`、`Category.php:275/327`、`RechargeOrder.php:241/286`、`Order.php:264/308`），由票据派生、非独立 secret