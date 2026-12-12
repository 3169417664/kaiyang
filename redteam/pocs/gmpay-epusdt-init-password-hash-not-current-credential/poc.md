## 判据（判断该泄露是否值得继续打）

拿到 `/admin/api/v1/auth/init-password-hash` 的返回后，**先看 password_changed**：

- `password_changed = false` → 泄露的 SHA-256 **就是当前生效口令**的指纹，破出明文可直接 `POST /admin/api/v1/auth/login` 换 JWT（这条链成立）。
- `password_changed = true` → 泄露的 SHA-256 是**安装时初始口令**的指纹，管理员已改密，**当前登录凭据与之无关**，破出也无用（这条链不成立，别浪费算力）。

## 源码根因（GMWalletApp/epusdt v2.0.0, `src/model/data/admin_user_data.go`）

```go
// L42-71 EnsureDefaultAdmin(): 首次建号
password = randomAdminPassword()          // 16 字节 crypto/rand 的 hex = 32 hex = 128 bit 熵
hash, _ := HashPassword(password)         // admin_users.password_hash = bcrypt(plain)
initAdminPasswordStateTx(tx, password)    // system.init_admin_password_hash = sha256(plain)

// L108-132 initAdminPasswordStateTx(): 写 _plain/_hash/_fetched=false/_changed=false

// L268-340 UpdateAdminUserPassword() 改密：
tx.Model(&mdb.AdminUser{}).Update("password_hash", bcrypt(newPlain))  // 只改这一处
newHash := HashInitialAdminPassword(newPlain)
changed := subtle.ConstantTimeCompare([]byte(initHash), []byte(newHash)) != 1
upsertSettingRow(... SettingKeyInitAdminPasswordChanged, "true"/"false")
// ★ 关键：system.init_admin_password_hash 自身全程不被更新，永远是安装时的指纹

// L246-249 VerifyPassword(): 登录只走 bcrypt
bcrypt.CompareHashAndPassword([]byte(hash), []byte(plain))
```

前端 `sign-in-*.js` 同构判定：`o.available && !o.password_changed && o.algorithm==='sha256' && !!o.password_hash` —— 只有「未改密」才把哈希当初始口令做本地比对。

⇒ `password_changed=true` 的语义 = 「新口令 ≠ 初始口令」。初始口令是 128 bit 随机 hex（`randomAdminPassword()` 16 字节），字典命中概率约 1e-38。

## 三条零目标流量的快速验证（判断「能不能打」）

**1) 前端 bundle 同源核对**（坐实不是版本猜测）
```
curl -s --noproxy '*' https://<host>/ | grep -o 'assets/sign-in-[^"]*\.js'
curl -s --noproxy '*' -o t.js https://<host>/assets/sign-in-XXXX.js
# 与本地源码 src/www/assets/ 同名文件比 md5，一致即同源
grep -o 'password_changed[^;]\{0,120\}' t.js   # 应看到 !o.password_changed 前置
```

**2) bcrypt 时序对照**（一条命令区分登录读的是 bcrypt 还是泄露的 SHA-256）
对已存在用户名与随机不存在用户名各发 n=5 次登录，比 median：
```
已存在用户 median ≈ 500-520ms ; 不存在用户 median ≈ 420-430ms
恒定 ~80ms 差额 = bcrypt(DefaultCost=10) 的代价
```
源码 L240 只在 `user.ID != 0` 时执行 `CompareHashAndPassword`，因此这个差额直接反证「登录不消费泄露的 SHA-256」。

**3) 离线全量核验**（本地、零流量、~33s）
```
import hashlib
t = "<64hex>"; n=0
for line in open("/root/wl/rockyou.txt","rb"):
    n+=1
    if hashlib.sha256(line.rstrip(b"\r\n")).hexdigest()==t: print("HIT"); break
```
rockyou 全量 14,344,391 条 0 命中，与 128 bit 随机熵吻合。

## 「拿初始口令明文」的唯一出口已在现网关闭

源码 `src/install/installer.go`：
- L72-79 `InstallSubmitResponse.InitPassword`（注释：returned only while the plaintext is still available）
- L131-132 `api.GET("/install/defaults", h.GetDefaults)`、`api.POST("/install", h.Submit)`

只有安装向导会输出初始明文。实测已初始化实例：
```
/install            → 404 / 106B {"status_code":404,"message":"Not Found"}   (非 302 到向导)
/install/defaults   → 404 / 106B
/api/v1/install     → 404 / 106B
/setup              → 200 / 7808B (SPA 软壳，对照组，证明 404 是应用级路由不存在而非 WAF)
```
明文旁路端口（如 :8000）同路径同样 404。

## 其它旁路也别浪费时间

- **Redis 读 JWT 密钥**：`grep -rn redis src/` 在 epusdt 源码**零命中**，该应用不用 Redis；同机 Redis 里的 key 属别的应用。
- **settings 读 jwt_secret**：`ListSettingsByGroup()` L285-293 用 `Not("key", sensitiveSettingKeys)` 显式过滤 `jwt_secret` + `init_admin_password_*` 四键。
- **公开 config 泄 okpay**：`GetPublicConfig()` L97-104 以 `ctx.Get(middleware.AdminUserIDKey) != nil` 为前置才回 `shop_id`/`shop_token`/`APIURL`；匿名侧只有 `{enabled, allow_tokens}`。
- **自建管理员**：admin 路由表无任何 admin-users 增删改接口；`EnsureDefaultAdmin` 仅单账号（count>0 直接 return）。
- **JWT 伪造**：`EnsureSecret()` 用 crypto/rand 32 字节生成，非硬编码；HS256 密钥不可猜。

## 坑

- 必须 `--noproxy '*'` 直连，走代理会 TLS EOF / 假阴性。
- `/admin` `/` `/version` `/swagger` `/openapi.json` `/setup` 都返回同一 7808B SPA 软壳，别把 200 当后台入口。
- 该端点只有 GET 注册在公开组，POST/PUT/PATCH/DELETE 全 401 —— 不能用它改密。
- 登录面无服务端限速（连发 6 次无 429/无锁定），但仍按弱凭据验证纪律 ≤50 次/入口。

## 定级口径

- `password_changed=false` 且可破出 → **critical**（可 mark-paid 伪造到账）。
- `password_changed=true` → **medium/low**（仅泄露已废弃指纹 + 改密状态 + available 标志）。别按 high 报。