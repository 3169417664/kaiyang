# 稳定错误码型账号枚举：USER_NOT_EXISTS vs EMAIL_NOT_VERIFIED

## 漏洞形态
登录 / 找回密码接口把「账号不存在」和「账号存在但邮箱未验证」拆成两个不同业务码返回：

| 输入 | 返回 |
|---|---|
| 不存在的账号 | `70106` / `USER_NOT_EXISTS` |
| 存在但邮箱未验证 | `70108` / `EMAIL_NOT_VERIFIED` |
| 存在且已验证、口令错 | 通用凭据错误（与 70106 不同） |

三态可区分 ⇒ 零凭据批量判定「该邮箱是否注册过」，不需要发信、不需要验证码。

## 前置条件
- 目标为自研 JSON API（`{"code":...,"msg":"..."}` 信封），无图形码 / 无 Turnstile 前置。
- 零账号零 Cookie；`curl -sk --noproxy '*'` 直连（mitm 代理会改写信封或注入拦截页 = 假阴性）。
- 串行 ≥1.5s，只用自有邮箱或点值抽样，不要跑全量字典。

## 一、两发定性（顺序不能反）
```bash
H='https://&lt;api-host&gt;'; J='Content-Type: application/json'
# ① 阴性基线：随机高熵邮箱 → 期望 70106 USER_NOT_EXISTS
curl -sk --noproxy '*' -X POST "$H/api/login" -H "$J" \
  -d '{"email":"nouser_zz99@example.org","password":"WrongPass_x"}'
# ② 正样本：一个已知存在但未验证的邮箱 → 期望 70108 EMAIL_NOT_VERIFIED
curl -sk --noproxy '*' -X POST "$H/api/login" -H "$J" \
  -d '{"email":"&lt;self-registered-unverified&gt;","password":"WrongPass_x"}'
```
**判据：两个业务码同时出现且稳定可复现**，而不是靠响应字节数或文案差异猜。

## 二、找回密码侧交叉验证（证明不是登录分支独有）
```bash
curl -sk --noproxy '*' -X POST "$H/api/forget-password" -H "$J" \
  -d '{"email":"nouser_zz99@example.org"}'
curl -sk --noproxy '*' -X POST "$H/api/forget-password" -H "$J" \
  -d '{"email":"&lt;self-registered-unverified&gt;"}'
```
两侧都能区分 ⇒ 结论是「账号模型把状态外泄」，不是单接口实现失误；只在一侧出现则降级为单点缺陷。

## 三、必做的负向校准
1. 同一邮箱连发 3 次，码必须一致（排除风控随机码）；
2. 已注册且已验证 + 错口令，返回应是「凭据错误」而不是 70106/70108（排除「凡失败都回 70106」的假 oracle）；
3. 把 `email` 传成数组 / 空串 / 超长串，应回参数错误而不是 70106（排除类型混淆干扰）。

## 四、影响与边界
- **成立**：零凭据、零发信成本地判定任意邮箱是否在本站注册（含邮箱验证状态），可先筛出真实用户再做定向弱口令验证/钓鱼。
- **不成立**：不给出任何口令，也没有绕过认证；枚举本身不等于账号接管。
- 合规：只做点值抽样（个位数），不导出用户清单；命中邮箱不回填到任何外发内容。

## 五、修复
- 登录与找回密码统一返回「凭据无效」/「如账号存在已发送邮件」，不区分账号状态；
- 内部保留细分错误码但只在服务端日志使用；
- 对忘记密码与登录统一按 IP + 账号双维度限速。

## 证据锚点
task#239 / finding_id=3282（finding_checks.verdict=verified，findings.status=confirmed）：`/api/login` 与 `/api/forget-password` 对不存在账号稳定返回 `70106 USER_NOT_EXISTS`，对存在但邮箱未验证账号稳定返回 `70108 EMAIL_NOT_VERIFIED`，两码可区分且在找回密码侧同样成立。