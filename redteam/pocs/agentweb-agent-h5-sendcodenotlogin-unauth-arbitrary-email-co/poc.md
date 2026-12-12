# 代理后台 agent_h5 /agent/api/v1/member/sendCodeNotLogin 未认证任意邮箱发码

## 一、结论

`/agent/api/v1/member/sendCodeNotLogin` 是 H5「修改邮箱」流程的验证码发送接口，前端封装为
`r(e,t,{needToken:!1})` —— **免 token**，且走明文 `/agent/api` 路径（不经 /xxxx/ AES 信道）。
服务端只做邮箱域名白名单（gmail / outlook）的格式判断：

- 不校验 `sendName` 对应的代理账号**是否存在**；
- 不校验 `address` 是否**属于**该 `sendName`。

因此零凭据即可让服务端向任意 outlook/gmail 地址发送验证码邮件 → 未认证任意邮箱发信 /
邮件轰炸原语；「发送成功 / 发送类型错误」的文案差异还可能作为账号-邮箱绑定关系的探测面
（本次未用真实账号做正控，oracle 部分未测）。

## 二、请求

```
POST /agent/api/v1/member/sendCodeNotLogin HTTP/1.1
Host: <AGENT_H5_HOST>
Content-Type: application/json;charset=UTF-8
X-API-SITE: <SITE_ID>            # 站点族常见 9037
X-Api-XXX: <BUNDLE_STATIC_VALUE> # 前端硬编码公开常量（非凭据）
X-API-CLIENT: agent_h5

{"address":"<任意邮箱>@outlook.com","cate":"1","sendName":"<不存在的代理账号>","type":"1"}
```

静态依据：`member-*.js` 中 `sendCodeNotLogin` 封装为 `r(e,t,{needToken:!1})`；
H5 修改邮箱流程发送体为 `{address, cate:"1", sendName, type:"1", version}`。

## 三、回显

| 请求 | 响应 |
|---|---|
| `{}`（对照） | `200 {"data":{},"message":"发送类型错误","status_code":6008}` |
| 不存在账号 + 任意 outlook 地址 | `200 {"data":{},"message":"获取验证码成功","status_code":6000}`，耗时约 3.4s |

对照说明：同一路径、同一头部下空体返回业务错误码 6008，证明服务端已进入业务逻辑，
之前的 403/拦截属内容级 WAF 而非路径封锁。

## 四、判据

1. 无 Cookie / 无 `X-API-TOKEN` 能拿到 6000（而非 401/403/需登录）；
2. `sendName` 用随机不存在的账号名仍返回「获取验证码成功」；
3. `address` 与 `sendName` 无任何归属关系仍返回成功；
4. 响应耗时显著高于普通接口（秒级），提示真实触发外部 SMTP。

## 五、能力边界（未验证部分）

- 未验证收件箱真实收到邮件；
- 未用真实代理账号做正控，故「文案差异 = 账号-邮箱绑定 oracle」仅为方向，未测；
- 响应体无 codeId，无法进一步验证码爆破链路。

## 六、关联

同代码族（agent_h5 / agentweb，X-API-SITE 静态头）已沉淀：
- 极验 v4 `validateGeeCheck` 未认证判过 → 登录闸门绕过；
- `forgetPassWord/*` 未认证读密保问题 + 账号/邮箱配对 oracle；
两条可与本条组合成「未认证 → 账号探测 → 验证码/登录链」的完整打法。