## 场景

前端泄露 Cognito IdentityPoolId 后，匿名 GetId → GetCredentialsForIdentity 通常只能拿到 guest 角色。很多人会想"再注册/登录一个自身账号，用用户的 token 换 authenticated 角色"。这一步是否值得做，先花 1 次调用判定。

## 判据（本环境实测）

调用 GetId 时附带 `Logins`（任意 provider 名 + 任意伪造 token）：

- 返回 `400 NotAuthorizedException: Identity pool - <id> does not have identity providers configured.`
  → **池内没有配置任何 IdP**（Auth0 / Cognito user pool / OIDC / SAML / developer provider 全无），
  不存在 authenticated 角色映射。**不要再花时间拿用户态 token**，权限就是这个 guest 角色。
- 返回 `400 NotAuthorizedException: Logins don't match...`（在 GetCredentialsForIdentity 上）配合 GetId 报 IdP 未配置
  → 同上，纯 guest。
- 返回与 token 有效性相关的错误（Invalid login token 等）→ IdP 已配置，可继续尝试真实 token 换 authenticated 角色。

## 本目标实测回显（supervielle / us-east-2:930810d9-…）

```
GetId(IdentityPoolId=..., Logins={"auth.admin.financiacion.supervielle.com.ar":"bogus"})
  → 400 NotAuthorizedException: Identity pool - us-east-2:930810d9-… does not have identity providers configured.
GetId(..., Logins={"lenk-supv-prd3-b2b.us.auth0.com":"bogus"})   → 同上
GetId(..., Logins={"auth0":"bogus"})                              → 同上
GetId(..., Logins={"cognito-idp.us-east-2.amazonaws.com/us-east-2_FAKEID":"bogus"}) → 同上
GetCredentialsForIdentity(..., Logins={...})                      → 400 Logins don't match.
```
同池不带 Logins 的 GetId/GetCredentialsForIdentity 仍 200，证明 guest 通道正常、IdP 通道不存在。

## 配套结论

对同一目标：guest 角色只持有单 AppMonitor 的 `rum:PutRumEvents`（真实写入 200），
`rum:GetAppMonitor / ListAppMonitors / GetAppMonitorData / ListTagsForResource`、
CloudWatch 指标、S3、IAM、STS AssumeRole、X-Ray/Pinpoint/AppSync/Amplify/Logs/CloudTrail 全 403。
即"监控数据可写、不可读、不可升级"。