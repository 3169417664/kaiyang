## 结论
staging.money.com 与 qa.money.com 的 /user/api 服务端动作面与生产（13 个已知动作，含隐藏 oauth_connections/revoke）**差集为空**。34 个越权/管理类候选全部命中 catch-all 壳，无任何非壳响应。

## 可复用的判据与坑（比结论更值钱）
1. **md5 不能直接比**：staging 壳内嵌 `tw-f-<uuid>/tw-m-<uuid>` 随机 UUID，同一动作两次请求 md5 都不同。必须先
   `re.sub(rb'[0-9a-f]{8}-[0-9a-f]{4}-...', b'<UUID>', body)` 归一，再比 md5。归一后 staging 所有不存在动作 = `56f792e5ab4aa9c54e1f72e019aa85a6`，len=162780，HTTP=404。
2. **qa 壳会回显路径 5 次**：长度严格 `165643 + 5*(len(action)-16)`，HTTP=418。长度差异**不是**路由存在信号（impersonate 11→165618、admin 5→165588、impersonate_user 16→165643）。
3. **阳性对照**：无 cookie `POST /user/api/whoami?draft=true` 两环境均 `200 / 40B {"status":"fail","error":"Empty token."}` —— 存在但需鉴权的路由不需要会话也能被识别，所以"会话拿不到"不妨碍做存在性差分。
4. 生产 catch-all 是 `302 → https://money.com/_404/`，与 staging(404 壳)/qa(418 壳) 三态不同，**跨环境不能对比 md5**，只能各自比各自环境的随机动作基线。

## 通道
```
curl -sS -k --noproxy '*' --resolve staging.money.com:443:13.33.67.115 \
  -X POST -u money:money -H 'Content-Type: application/json' \
  --data-binary '{}' 'https://staging.money.com/user/api/<action>?draft=true'
```

## 未覆盖
- 仅 POST（Element 用户 API 全 POST），GET-only 路由未测。
- 未取得有效 __mut（ftc1391probe@example.com / ftc943probe3@example.com 的口令均已在 signin 上失效），故"按 uid/email 建他人会话"这类需要会话语义的复核未做；若后续要复核需重新走 secure.money.com 免验证码建号。
