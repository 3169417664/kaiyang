## 结论

XYAdmin（RuoYi 风格 /prod-api）自定义登录链 `GET /login/ticket` → `POST /login/{sign}` 中：

- `Login-Ticket` 校验真实存在（无效 ticket → `{"code":500,"msg":"登录票据无效或已过期，请重试"}`）。
- ticket 会绑定 **Visitorid**：
  - 两次请求使用**相同** Visitorid → `200 {"code":200,"msg":"登录成功！","data":{"value":"ok"}}`，仅 Set-Cookie timestamp/secret，**无 data.user / data.authorization**；随后 `GET /getInfo` 恒 `401 请重新登录`。
  - 两次请求使用**不同** Visitorid → `200 {"code":500,"msg":"登录失败"}`。
- 因此 `登录失败` **不是**口令错误判据，而是 Visitorid-ticket 不一致。
- 决定性对照：相同的 Visitorid 下，发送**空 body `{}`** 同样返回 `登录成功！{value:ok}`。说明 handler 未校验口令。

## 复现要点

```
GET /prod-api/login/ticket            (header: Visitorid: V, Scheme: https:, Timestamp: ms, X-Forwarded-For: <内网IP>)
POST /prod-api/login/{sign}           (同 Visitorid V, Login-Ticket: <ticket>, body 任意)
sign = md5(reverse(username+password+googleCode+uuid+safeStr) + "@")
password = base64(md5(明文)); safeStr = md5(floor(now/1000))
```

- 对照 A：`V` 一致 + body `{}` → 200 登录成功 {value:ok}
- 对照 B：`Visitorid` 改成另一个 32 位随机串 + 同样的 body → 200 登录失败

若 A 的返回里没有 user/authorization（getInfo 401），则目标登录端点不存在弱口令判据，换方向（如 link 登录、扫码登录、配置泄露），不要继续跑字典。

## 边界

- 网关按真实出口 IP 短窗限流，突发 >~10 发回 `{"code":500,"msg":"非法请求"}`，停 90–120 秒恢复；XFF 必须是内网段（127/10/172.16-31/192.168）才放行，公网段一律非法请求。
- 该结论仅证明此登录 handler 不做口令校验；不代表同栈其它会话入口（link/扫码）不可用。