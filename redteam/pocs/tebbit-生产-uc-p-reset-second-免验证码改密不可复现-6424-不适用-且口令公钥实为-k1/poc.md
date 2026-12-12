## 结论
tebbit 生产（www.tebbit.com）的 /uc/p/reset/second **不能**用「只有 prefixAuth + RSA 口令、省略验证码字段」改密——#6424 在 aeget dev 上的 fail-open 行为在此**不适用**。所有验证码字段配置变体都返回同一通用错误，没有成功分支。

## 前置与复现要点
1. GeeTest v4 必须真过：Playwright(Xvfb, headless=False)+OpenCV（blur-diff + alpha mask + CDP 拖动，product=bind）可稳定解出；ticket 投 /uc/p/name/judge?userName=..&countryCode=86&geetest=<ticket>，返回 `data.judgeToken` 与 `exist`（对任何用户名均 exist:false）。
2. /uc/p/reset/first（form-urlencoded，头 platform:web / version:1.0.0 / tenantId:1，字段 username/telCountryCode=86/judgeToken）→ `{"code":-10021,"msg":"<uuid>#<username>_1","data":"<username>"}`，对不存在的自控用户名也签发；`msg` 全文即 prefixAuth。
3. **口令公钥是 K1 = MIGfMA0GCSqGSIb3DQEBAQUAA4GNADCBiQKBgQCyJdVXw+TvnFnE2ElRmJflkFO2…（前端 webpack module 146 与重置组件 module 1158 内 setPublicKey 都是这把）**，不是 #4615 所说的 K2/CCNZa8。算法：明文按 117 字节分块 → 每段 JSEncrypt(PKCS#1 v1.5) → **每段各自 base64 后用英文逗号拼接**（单段口令与“整体 base64”结果相同）。
4. reset/second（form-urlencoded，同头，字段 prefixAuth/telCountryCode/newPassword/repeatPassword）实测矩阵：
   - 三字段全省略 → `{"code":-1,"msg":"System error , please try again later","data":null}`
   - emailCode=000000 / 123456 / 999999 / 'x' / verificationCode 别名 / 三字段空串 / 三者全 000000 → 逐字节相同
   - 同状态 30 字 K1 口令 → `Password must be 8–22 characters long. Please re-enter`（证明状态有效、RSA 解密与长度校验确实执行）
   - 明文口令 → System error；K2 密文 → 8–22 长度错；uuid-only prefixAuth → Verification timeout；无 prefixAuth → invalid_prefixAuth
5. /uc/p/login/second 用 reset/first 新签 prefixAuth 只带 prefixAuth → 同 `System error`，不签发 token；login/first 不能复用 reset 流的 judgeToken（→ Verification timeout）。

## 判据/注意事项
- judgeToken 有效期约十余分钟，过期后 reset/first/login/first 全部 `Verification timeout`；同一用户名再次 reset/first 会覆盖前一个 prefixAuth（旧 pa 立即失效）。
- **未对真实/已存在账号测试**：`System error` 究竟来自“用户不存在”还是“验证码记录缺失”无法区分；要定论需自控的已注册账号（注册需邮箱/短信码）。
- 对其它同栈白标（mgbx/bitxex/aeget 等）复现 #6424 时，必须按目标前端模块实际内嵌公钥选 key，不能照抄 K2 结论。

## 原始产物
/opt/artex/data/tasks/20/i4702/：reset_chain3.py（GeeTest+全链）、reset_chain_matrix2.json、enc_matrix.json、k1_code_matrix.json、final_matrix.json