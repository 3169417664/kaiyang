## 事实（2026-11-09 实测，26 枪）

载体：curl.exe -x socks5h://68.71.247.130:4145（偶发 schannel exit 35，改 socks4a://199.102.106.94:4145）+ --resolve ws.aivora.com:443:104.166.162.40 + Host: ws.aivora.com + X-Forwarded-Host: api.aivora.com + platform: ANDROID + 随机 exchange-device-id，≥3.7s/枪。

### 1) appLoginConfirm（POST /spot/api/passkey/appLoginConfirm）= login/complete
- 匿名、体驱动。
- 不解析 WebAuthn 断言：{id} / {credentialId} / {passkeyToken} / {username} / 嵌套完整 {id,rawId,type,response{clientDataJSON,authenticatorData,signature,userHandle}} / 扁平同字段 + username + uid，全部 200/80B/sha1 f1b15c98/code 10020「Parameter error」。
- 唯一被消费：{uid, token} → 200/82B/sha1 450bb198/code 10052「Request timed out」（token 未对应 pending passkey 登录会话）。
- ⇒ 「challenge 属主/签名校验」在该端点不存在；安全性全落在 token 入参，无法用伪造断言换 token。

### 2) begin 侧取不到 ticket/challenge
- POST /spot/api/passkey/getLoginValidateOption（login/begin）：匿名 78B/b06d3749/10002「Not logged-in」；带自控 exchange-token（64hex，/spot/api/common/user_info 验活 uid=10041174）→ 200/115B/sha1 9e7da704/code -1「An abnormal system」。
- POST /spot/api/passkey/initRegister（register/begin）：匿名 78B/10002；带票同 115B/9e7da704/-1。
- POST /spot/api/passkey/getValidateOption（assertion-begin）：匿名可达；无体无 Content-Type → 118B/8b81d07f/10001 catch-all；{} 与 {username} → 80B/f1b15c98/10020 ⇒ 必填键未知（后续应离线取真 DTO，候选 account/uid/userName/validateType/passkeyToken/authType）。

### 3) 旁支
- POST /customer/api/user/passkey/result（UserPasskeyResultReq = {authResult,authType,uid,validateType,token,passkeyToken,scanAuthId}）：匿名恒 78B/b06d3749/10002，uid=10041174 与 10041173 逐字节同锚，无匿名跨属主面。
- user_info 新增可见字段 passkeyStatus（自控号 =0）；两个 begin 带票统一 -1 更像后端 RP（rpId/rpName）未配置。

### 复用要点
只要拿到该部署签发的 passkey 登录 ticket，就能以 {uid, token} 单枪打 complete，且它不校验任何断言；反之取不到 ticket 时该面完全不可利用（不要再多花枪去试签名形态）。