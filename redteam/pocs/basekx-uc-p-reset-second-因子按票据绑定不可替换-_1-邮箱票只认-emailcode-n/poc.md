## 结论矩阵（reset/first 票据，suffix _1）

| 提交形态 | 响应 |
|---|---|
| prefixAuth + emailCode=随机6位 | 200 / 65B `{"code":-1,"msg":"Email verification code not right"}` |
| prefixAuth + googleCode=随机6位 | 200 / 65B `{"code":-2,"msg":"Please input verify code in email"}` |
| prefixAuth + phoneCode=随机6位 | 200 / 65B 同上 -2 |
| googleCode + emailCode | 200 / 65B code -1（emailCode 被求值，googleCode 被忽略） |
| 三键同时 / phoneCode+emailCode | 200 / 65B code -1 |
| 不传码 / 错键名 emailCodes / 三键空串 | 200 / 65B code -2 "Please input verify code in email" |
| 旧/失效票据（任意键） | 200 / 120B `Verification timeout, click Cancel to fill in the information again on the previous page` |

判读：因子按票据后缀绑定（_1=邮箱），不是按提交键求值；无因子替换/降级路径。票据在 ≥10 次提交后仍有效（无消费、无计数，与 fact#8646 的 40/40 一致）。

## newPassword 编码现状

- 明文 `Qz9!Sentinel8676x`（16 位）→ 进入 65B 验证码分支。
- 前端 bundle 内 RSA 公钥（chunks/63 的 `CyJdVX…`、main 的 `CCNZa8…` 两把均试）PKCS1v15+base64 密文 → 200 / 86B `{"code":-1,"msg":"Password must be 8–22 characters long. Please re-enter"}`。
=> 当前后端按提交值本身做长度校验，不再（或未）解密；复现重置链请传明文口令。

## 未测项（依赖阻塞）

零 GeeTest 的 `/uc/p/oauth/third/before` 对已注册自建账号 B 返回 104B "Too many incorrect password attempts…"（账号口令锁定态，app 平台/telCountryCode 空变体同样 104B），其余自建邮箱均为 62B 未注册；因此"third/before 票据能否直接投 reset/second（重置链是否缺图形验证前置）"待账号解锁后补测：取 232B 票据后投 reset/second，65B 分支=接受，120B=拒绝。