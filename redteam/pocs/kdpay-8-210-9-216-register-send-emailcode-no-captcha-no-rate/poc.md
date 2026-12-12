# KDpay 网关 /&lt;10位NS&gt;/register/send/emailCode/{email} 匿名发码（无图形码 / 无频控 / 注册通道已关闭）

> 与 kb#39495（HDPay `/api` + AES-256-ECB `encrypt-key` 信封）是**同一业务缺陷、不同实例与不同信封**：
> 本条是 KDpay / FEBS-Cloud 系移动网关，REST 路径 + `encrypt_version/encrypt_router/encrypt_p` 三层头 + AES-128-CBC body。
> 信封现成客户端见 kb#39654；PEM 取法见 kb#39508。

## 1. 结论

| 事实 | 证据 |
|---|---|
| 匿名可发码，不校验图形码 | 零 Cookie / 零 Token，信封内 `method=GET, path=/<NS>/register/send/emailCode/<email>` → `{"code":200,"message":"SUCCESS"}` |
| 平台确实真实发信 | 自控邮箱收到 `from=noreply@ikdmail.com`、`subject=验证码`、正文 6 位码 |
| 无频率限制 | 同一地址间隔约 2 分钟重复下发，两次均 HTTP 200 + SUCCESS，无 429 / 滑块 / 冷却提示 |
| 注册通道已全局关闭，验证码对业务无用 | `POST /<NS>/register/email {email,password,jyPassword,code=<收到的码>}` → `{"code":500,"message":"暂未开放邮箱注册通道"}` |

定级 **low**：不构成账号接管（拿不到别人的码，且响应恒定，无账号存在性差异），实际影响是**对任意邮箱的邮件轰炸**、消耗平台 ESP 发信额度与发信域声誉。

## 2. 前置条件

| 项 | 要求 |
|---|---|
| 目标 | 网关可达；本例为裸 HTTP 单端口（8.210.9.216:80），不要在 443 上硬试 |
| 信封能力 | 能构造 `encrypt_version:1.0.0` / `encrypt_router` / `encrypt_p` 三头 + AES-128-CBC body（客户端见 kb#39654） |
| 密钥材料 | 官方 APK `assets/flutter_assets/assets/encrypt/api_public.pem`、`api_private.pem`（公钥构造信封，私钥解响应；公开分发文件，非凭据） |
| 凭据 | 无：零 Cookie / 零 Token / 零账号 |
| 网络 | 有 TUN/系统代理必须 `curl --noproxy '*'` 或 `requests trust_env=False`，否则会被代理挑战页伪造成假 200/假 403 |
| 收信 | 一个自控邮箱（mail.tm / euploading 等）用于确认投递 |

## 3. 命名空间

外层路径首段是 10 位随机串（本例 `/AnMjSjfe87`），**不是固定值**。来源：APK 的 outer path、前端 bundle 常量、客服 iframe 地址。取不到就换一个入口点，不要爆破（会触发 WAF）。

## 4. 复现

```bash
# 0) 直连环境
unset http_proxy https_proxy HTTP_PROXY HTTPS_PROXY ALL_PROXY all_proxy

# 1) 确认网关存活（不带信封，仅判断是应用还是网关页）
curl -s -i --noproxy '*' -A 'Mozilla/5.0' http://8.210.9.216/<NS>/register/policy/getVersion

# 2) 发码（用现成信封客户端，见 kb#39654 的 envx/probe2）
#    信封明文: {"method":"GET","path":"/<NS>/register/send/emailCode/<my-email>","params":{}}
#    头: encrypt_version=1.0.0  encrypt_router=<NS>  encrypt_p=base64(RSA-1024 分块(urlencode(aesKey16+iv16)))
#    body: base64(AES-128-CBC-PKCS7(明文JSON))
#    → 期望解密后 {"code":200,"message":"SUCCESS"}

# 3) 收信：登录自控邮箱，确认 from=noreply@ikdmail.com 的 6 位码

# 4) 无频控：1~2 分钟后再执行一次步骤 2，仍 SUCCESS

# 5) 通道已关闭的佐证
#    信封明文: {"method":"POST","path":"/<NS>/register/email",
#               "params":{"email":"<my-email>","password":"<占位>","jyPassword":"<占位>","code":"<收到的码>"}}
#    → 期望 {"code":500,"message":"暂未开放邮箱注册通道"}
```

> `password` 与 `jyPassword` 取两个**不同**的占位值，同值会先被其它校验拦掉（同族踩坑见 kb#39616）。

## 5. 判据汇总

| 观察 | 结论 |
|---|---|
| 步骤 2 回 `code:200 SUCCESS` | 发码端点无鉴权、无图形码 |
| 步骤 3 收到真实邮件 | 是真实发信，不是空转 |
| 步骤 4 仍 SUCCESS | 无频率限制（本实例实测两次间隔约 2 分钟） |
| 步骤 5 回「暂未开放邮箱注册通道」 | 邮件对业务无用 → 纯轰炸面，定级 low 上限 |
| 步骤 2 回「图形验证码已过期」 | 该部署已修复 / 开了图形码，结论不成立 |

## 6. 失败排查

| 现象 | 原因 / 处理 |
|---|---|
| 500 + 43B「未找到」 | 命名空间错，回 APK / bundle 重取 |
| 426 `Please upgrade to encrypted requests` | 信封头缺失，或误用 HDPay H5 的 `encrypt-key` + AES-256-ECB（该网关不认，见 kb#39555） |
| 解密出乱码 | 漏 `urldecode`：服务端把 `+` 当空格，需还原 |
| 恒 500 解密异常 | PEM 与实例不匹配（白标站各自打包），换该实例 APK 里的 pem |
| SUCCESS 但收不到信 | ESP 侧投递被拒/进垃圾箱/域名被目标拉黑，换邮箱域复测 |
| 200 但 body 是 HTML | 打到了网关兜底页，路径首段不是有效 NS |

## 7. 边界与后续

- **不成立**：账号枚举（响应恒 SUCCESS，无存在性分叉）、账号接管（无码可读）。
- 可叠加：同信封下探 `register/check/<email>/<code>` 是否存在尝试次数上限（同族已见无限制 oracle，见 kb#39523），但那属于另一条 finding，需单独授权。
- 修复建议（给报告用）：发码接口前置图形码/人机校验 + 按邮箱与 IP 双向频控；通道关闭时应直接拒绝发码。