## 源码依据（1Panel-dev/1Panel commit a922e5bfaeb806bd951217295c3b0dfcd21b9a54）

### core/app/api/v2/auth.go — Login()
```go
ip := common.GetRealClientIP(c)
if global.IPTracker.IsLocked(ip) { helper.BadAuth(c, "ErrLoginLocked", nil); return }
needCaptcha := global.IPTracker.NeedCaptcha(ip)
if needCaptcha {
    if errMsg := captcha.VerifyCode(req.CaptchaID, req.Captcha); errMsg != "" {
        helper.BadAuth(c, errMsg, nil); return          // "ErrCaptchaCode"
    }
}
entranceItem := c.Request.Header.Get("EntranceCode")
var entrance []byte
if len(entranceItem) != 0 { entrance, _ = base64.StdEncoding.DecodeString(entranceItem) }
if len(entrance) == 0 {
    if cookieValue, err := c.Cookie("SecurityEntrance"); err == nil {
        entrance, _ = base64.StdEncoding.DecodeString(cookieValue)
    }
}
user, msgKey, err := xpack.AuthProvider.Login(c, req, string(entrance))
if msgKey == "ErrAuth" || msgKey == "ErrEntrance" || msgKey == "ErrNoneNode" {
    if msgKey == "ErrAuth" { global.IPTracker.RecordFailure(ip); global.IPTracker.SetNeedCaptcha(ip) }
    helper.BadAuth(c, msgKey, err); return
}
```

### core/app/auth/auth.go — Login()（口令 → 入口 → 会话 的硬顺序）
```go
if info.Name != nameSetting.Value { return nil, "ErrAuth", ... }
if err = CheckPassword(priKey.Value, info.Password, passwordSetting.Value); err != nil { return nil, "ErrAuth", err }
if len(entranceSetting.Value) != 0 && entranceSetting.Value != entrance {
    return nil, "ErrEntrance", buserr.New("ErrEntrance")     // ← 直接 return，不下发 session
}
...
res, err := GenerateSession(c, sessionUser)                  // 只有入口匹配才走到这里
```

### core/utils/captcha/captcha.go — 验证码是算术题
```go
func VerifyCode(codeID string, code string) string {
    answer := store.consume(codeID)                  // consume 即删，一次性
    code = strings.TrimSpace(code)
    if codeID == "" || code == "" || answer == "" || answer != code { return "ErrCaptchaCode" }
    return ""
}
func generateQuestion() (question, answer string, err error) {
    // values[0]∈{0,1,2}: 0->"a+b=?"  1->"a-b=?"  default->"axb=?"   (160x48, gobold)
}
```

### core/init/auth/ip_tracker.go — 计数维度与阈值
```go
const ( MaxIPCount = 100; ExpireDuration = 30*time.Minute
        MaxFailedAttempts = 10; LockDuration = 5*time.Minute )
// NeedCaptcha(ip) / IsLocked(ip) / RecordFailure(ip) / SetNeedCaptcha(ip) 全部以 ip 为 map key
```

### core/utils/common/common.go — 客户端 IP 不可伪造
```go
func GetRealClientIP(c *gin.Context) string {
    addr := c.Request.RemoteAddr
    if ip, _, err := net.SplitHostPort(addr); err == nil { return ip }
    return addr
}
```
Router 侧：`Router.SetTrustedProxies(nil)`，且 `ResolveClientIP` 注释明确「Forwarded client address headers are never used for untrusted peers」。

### core/app/auth/passkey.go — 免锁定入口 oracle
```go
func PasskeyBeginLogin(c *gin.Context, entrance string) (*dto.PasskeyBeginResponse, string, error) {
    if err := CheckEntrance(entrance); err != nil { return nil, "ErrEntrance", err }   // 第一步就判入口
    config, msgKey, err := PasskeyConfig(c)
    ...
    if len(records) == 0 { return nil, "ErrPasskeyNotConfigured", buserr.New("ErrPasskeyNotConfigured") }
```
API 层把 ErrPasskeyNotConfigured 映射为 `helper.ErrorWithDetail(c, http.StatusNotFound, msgKey, err)`（HTTP 404）。

## 前端取值规则
`frontend/src/views/setting/safe/entrance/index.vue`
```js
const reg = /^[A-Za-z0-9]{5,116}$/;          // 合法入口字符集与长度
const random = async () => { form.securityEntrance = getRandomStr(10); };   // 默认随机 10 位
```

## 实测矩阵（http://35.154.115.247:33155，安全入口启用，根路径 1441B 拦截页）
| 组 | password | captchaID | captcha | 响应 |
|----|----------|-----------|---------|------|
| A | 三段式(错口令) | 省略 | 省略 | 200 44B `{"code":401,"message":"ErrAuth"}` |
| B | 三段式(同错口令) | 省略 | 省略 | 200 51B `{"code":401,"message":"ErrCaptchaCode"}` |
| C | 三段式(错口令) | 随机串 | 99999 | 200 51B `ErrCaptchaCode` |
| D | 三段式(错口令) | 真实 | OCR 算式求值 `'1'` | 200 44B `ErrAuth`（验证码层通过） |
| E | 三段式(错口令) | 真实 | 424242 | 200 51B `ErrCaptchaCode` |

A→B 的同请求分叉证明「省略 captchaID」不是绕过，而是 IPTracker 状态：首次请求该 IP 无记录 → NeedCaptcha=false → 直接跳到口令比对（返回 ErrAuth 并 RecordFailure+SetNeedCaptcha）；紧接着同一省略请求即被验证码拦住。

## 结论
1. 有安全入口的 1Panel v2 **不应作为在线口令审计目标**：命中口令只得到 ErrEntrance，拿不到 token；入口 36^10 不可枚举。
2. 验证码可自动通过（算术题 OCR + 本地求值，单轮 1/1），所以「验证码挡住了」不是真实阻碍。
3. 真正阻碍是 SecurityEntrance。拿到候选值后先用 passkey/begin 零成本验证（入口错=401「安全入口信息错误」，入口对=404 ErrPasskeyNotConfigured 或 200 含 sessionId），再用 EntranceCode 头打 login。
4. 锁定按 TCP 源 IP：10 次 ErrAuth 后 5 分钟 ErrLoginLocked，30 分钟不活动过期；XFF 无效，只能真换出口 IP。