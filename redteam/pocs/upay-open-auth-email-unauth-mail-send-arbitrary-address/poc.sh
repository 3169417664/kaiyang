# UPay 支付网关 /v1/api/open/auth/email 未认证邮件验证码下发

## 一、前置条件

- 目标为支付网关的 `/v1/api/open/auth/*` JSON API，邮件验证码端点 `POST /v1/api/open/auth/email`。
- prod `api.<domain>` 与 test `api-test.<domain>` 同构（实测两环境行为一致）。
- 零账号、零 Cookie、零 Authorization；`X-Captcha-Result` 头**可完全省略**。
- `curl --noproxy '*'` 直连（云边缘前置，走代理常被改写/不录制 ⇒ 假阴性）。
- 纪律：**单地址只投 1~2 次定性即可**，不要对第三方地址批量发信（等于借站方域名做 spam / 打站方发信信誉）；预算 ≤80 发、≤3 req/s。

## 二、步骤 1：主判据（匿名下发成功）

```bash
A='https://api.upay.ink'; J='Content-Type: application/json'
curl -sS -k --noproxy '*' -H "$J" -X POST "$A/v1/api/open/auth/email" \
  -d '{"email":"probe<rand>@example.com","type":"register"}' -w '\n[%{http_code}|%{size_download}]\n'
```

```text
HTTP 200 / 99B
{"code":"1","message":"success","data":null,"requestId":"req-9245e354-1807-4907-8b70-86ad269f931f"}
```

**未携带 `X-Captcha-Result`、无 `Authorization`**，仍返回成功。
同一请求在测试环境 `api-test.upay.ink` 上同样 `200 / 99B / code=1`（不同 requestId）。

## 三、步骤 2：证明"真的发信"而不是空桩（三条业务分支）

| 请求 | 响应 | 含义 |
|---|---|---|
| 同一邮箱、间隔 1s 重复发 | `{"code":"20048","message":"Email has send"}` | 服务端按**邮箱**记录了发送状态，冷却以邮箱为键，换地址即换计数 |
| `email="not-an-email"` 或 `"a@x,b@y"` | `{"code":"20047","message":"Send email fail"}` | 走到了真实 SMTP 发送分支并失败 |
| `type` 缺省 | `{"code":"10000","data":"Type must be one of [register forget bind]"}` | `type` 是枚举，三值都可匿名调用 |

> 只看到 `200 code=1` 只能说明"请求被受理"；**20047 / 20048 两个分支才是"服务端真的执行了发信与冷却判定"的决定性证据**。这是本条最有价值的方法论：拿业务层分支证明实现存在，而不是靠 200 推断。

## 四、步骤 3：关键对照（证明本端点不参与人机校验）

```bash
# 同站其它认证端点：不带 X-Captcha-Result
curl -sS -k --noproxy '*' -H "$J" -X POST "$A/v1/api/open/auth/login"  -d '{...}' 
curl -sS -k --noproxy '*' -H "$J" -X POST "$A/v1/api/open/auth/signup" -d '{...}'
#    → {"code":"10005","message":"Request forbidden"}   ← 人机校验生效

curl ... -X POST "$A/v1/api/open/auth/email" -d '{"email":"...","type":"register"}'
#    → {"code":"1",...}                                  ← 同一缺失条件下放行
```

⇒ `/auth/email` **根本没有接入人机校验**，不是"验证码被绕过"，而是该端点未注册该校验。这个对照必须做：它把"我们绕过了 WAF"和"这里压根没有门"区分开。

## 五、步骤 4：类型枚举

`type=register` / `forget` / `bind` 三种取值全部可匿名调用并回 `code=1`：
- `register`：注册验证码
- `forget`：找回密码验证码
- `bind`：绑定邮箱验证码

`forget` 与 `bind` 同样不受人机校验保护，意味着攻击面覆盖"账号找回"与"绑定操作"两个更敏感的场景。

## 六、附带观察（不单独定级）

响应头存在 CORS 全开组合：

```text
access-control-allow-origin: *
access-control-allow-credentials: true
```

该组合在浏览器规范下互斥（`*` + credentials 会被浏览器拒绝），属于配置缺陷，写进报告作为加固项，不单独定级。

## 七、判据表

| 观测 | 结论 |
|---|---|
| `200` + `{"code":"1","message":"success"}` + 无 Authorization 无 Captcha 头 | 匿名下发被受理（成立） |
| `{"code":"20048","message":"Email has send"}` | 冷却以邮箱为键 ⇒ 换地址即可继续 |
| `{"code":"20047","message":"Send email fail"}` | 真实 SMTP 分支 ⇒ 非空桩 |
| `{"code":"10005","message":"Request forbidden"}` | 该端点接了人机校验，本条不适用 |
| `{"code":"10000",...,"Type must be one of [...]"}` | 枚举契约，取到全部合法 type |

## 八、影响与定级

- **邮件轰炸**：对任意地址反复调用（换地址绕过冷却），持续给受害者邮箱塞验证码邮件。
- **发信信誉滥用**：以平台域名/发信通道向第三方投递，可被用于钓鱼正文投递与品牌信誉损耗。
- **不涉及**：不产生会话、不泄露账号数据、不构成账号接管。
- 定级 **medium**：可复现、零成本、影响第三方；但无数据泄露与权限提升。

## 九、证伪条件

1. 若补齐 `X-Captcha-Result`（或任意值）后行为不同 ⇒ 存在未观测到的第三层校验，需重新定性。
2. 若不同邮箱地址重复调用恒返回 `20048` 而不发信 ⇒ 冷却键不是邮箱、发信未真正发生。
3. 若非法地址也返回 `code=1` ⇒ 20047 分支不存在，"真实发信"证据失效，降级为纯契约探测。

## 十、失败时的常见原因

- **拿到 Cloudflare 挑战页 / 403**：出口被风控，换出口或用 `--resolve` 钉 CloudFront 边缘 IP（实测 `api.<domain>` 曾用 `18.245.86.43:443`）。
- **`code=10005 Request forbidden`**：打错了端点（`/auth/login` 或 `/auth/signup` 有人机校验），确认路径是 `/v1/api/open/auth/email`。
- **`code=20048` 一直不消失**：说明你在复用同一个探针邮箱，换新地址（`probe<rand>@example.com`）。
- **走代理全阴性**：MitM 会改写响应或直接断连，必须 `--noproxy '*'`。