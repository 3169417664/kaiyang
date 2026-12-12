## 目标/版本
Sangoma sangomartapi 17.0.29（FreePBX 17），RTAPI WebSocket: `ws://<PBX>:6082/`，JSON-RPC。
握手必须带 `x-real-ip`（否则服务端拒绝建会话）；连接成功返回 101。

## 阴性结论
`sangomartapi/node/kickstart.js` 反混淆后唯一含 `default_extension = '` 字符串拼接的 SQL 为：
```
async function au(x){ let q = "SELECT username FROM userman_users WHERE default_extension = '" + x + "'"; return await ge.single(re.query(q)); }
```
调用方只有 `switchvox.users.mfa.generateOtp`(cp) 与 `verifyOtp`(up)，二者均把 **session.extension** 传入；authFn 只校验 session.ipAddress。
而 session.extension 只在这两种情况下被写入：
1) 登录成功（口令校验通过，或 bypassLogin 且 userman 行命中）后赋值；
2) `jwtLogin` 通过 HS256 验签后的 JWT 载荷赋值。
`createSession` 无 extension 通道。因此预认证请求里 au(undefined) 只会拼出 `= 'undefined'`，无行→`.username` 抛 TypeError，注入串不进入 SQL。

其余两个疑似 sink：
- `... wc.device = <x> OR uu.default_extension = <x>`（VvDiY）：拼接前 `/^\d+$/` 校验，非数字直接返回；
- `... FROM pbxmfa_auth_via_<typeOfMfa> WHERE username='<ext>'`（lp/isMFAEnabled）：仅在 generateJwt 分支且前置 `Wo()→userman.checkCredentials` 口令校验。

## 复核探针（Python，需 websocket-client）
```python
# 单连接，1.1 req/s
rpc("switchvox.users.mfa.generateOtp", {"mfaType":"email"})
rpc("switchvox.users.mfa.generateOtp", {"mfaType":"email","extension":"1000' UNION SELECT 'pwned' -- -"})
rpc("switchvox.users.mfa.verifyOtp", {"mfaType":"email","otp":"1"})
rpc("switchvox.users.mfa.verifyOtp", {"mfaType":"email","otp":"1","extension":"1000' OR '1'='1"})
rpc("login", {"extension":"1000","password":"x"})
rpc("login", {"extension":"1000' OR '1'='1' -- -","password":"x"})
rpc("login", {"extension":"1000"})
rpc("login", {"extension":"1000' OR '1'='1' -- -"})
```
本轮实测输出：
```
[generateOtp] -1000 Cannot read properties of undefined (reading 'username')   0.197s
[generateOtp+inj-ext] 同上                                                    0.189s
[verifyOtp] 同上                                                              0.187s
[verifyOtp+inj] 同上                                                          0.185s
[login-benign] -32602 Login failed.                                           0.189s
[login-inj] 同 -32602 Login failed.                                           0.184s
[login-extonly] -32603 No matching account. Or, webrtc_client extension not found.
[login-extonly-inj] 同上
```
→ 无报错/布尔/时间分叉，注入点不可达。

## 何时可推翻
- 服务端版本回退到 FREEI-3045 修复前（login 拼接）；
- 或拿到任一有效 userman 用户名+口令（session.extension 被写入后 au() 才带上可控内容，但那时已是认证后）。
