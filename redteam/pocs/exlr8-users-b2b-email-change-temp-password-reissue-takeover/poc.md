# eXlr8 /v1/users/b2b 改 email 触发「新临时口令 + OTP 欢迎信」寄往新地址 → 登录身份接管原语

## 0. 一句话

对**已存在的真实 DP 行**发 `PUT /v1/users/b2b`（userID 不变，只改 email）时走的是「更新」分支而非新建分支：登录名被改写为新 email，同时系统向**新 email** 发出一封 Welcome 信，内含**新的 Temporary Password** 与 OTP。若新 email 由攻击者控制，则攻方拿到该 DP 账号的完整登录材料；`createdat` / `apisecret` 等既有字段保持不变、`isverified` 由 true 变 false。

> **与同族的区别（重要）**：同一写面在另一路径上表现为「凭据被销毁、永久锁死」（见 kb `kstore-crm-users-b2b-email-change-isverified-false-permanent`：改 email 后 `isverified=false`、原口令 401、回滚 email 也救不回、DTO 拒收口令字段）。本条记录的是**另一个后果**：锁定之外还向新地址**重新签发**临时口令 + OTP，把「锁死」升级成「接管」。两者共用触发点，结论不可互相替代。

## 1. 前置条件

- 写面：`PUT https://<platform-host>/v1/users/b2b`（Go 服务 platformExlr8）。
- 一枚能调该写面的 Bearer（本例 DP_ADMIN / SUPER_ADMIN 级）。
- `storeId: <store-slug>` 头（必带，缺了 401/403）、`Content-Type: application/json`。
- 一个**已存在**的 DP 行（不是新建），且其 email 可控/可观察 —— 测试时用自持邮箱，切勿对真实客户账号执行。
- 全程 `--noproxy '*'` 直连（该域走平台代理会改写响应）。
- 能收信的邮箱（接收 Welcome 信里的临时口令与 OTP）。

## 2. 基线（先证明行存在且状态已知）

```bash
H=https://stage-platform-<brand>.<domain>
TOK='<BEARER>'; SID='<store-slug>'; UID='<existing-dp-user-id>'

curl -sS -k --noproxy '*' "$H/v1/users/b2b?limit=200&email=<ORIG_EMAIL>" \
  -H "Authorization: Bearer $TOK" -H "storeId: $SID" -H 'Accept: application/json'
# 记下 userid / email / role / associateddpid / createdat / apisecret / isverified
```

## 3. 触发（只改 email）

```bash
curl -sS -k --noproxy '*' -X PUT "$H/v1/users/b2b" \
  -H "Authorization: Bearer $TOK" -H "storeId: $SID" \
  -H 'Content-Type: application/json' \
  -d '{"userID":"<UID>","email":"<ATTACKER_MAIL>","role":"<orig-role>","associatedDpID":"<orig-dp>"}' \
  -w '\n[%{http_code} %{size_download}B]\n'
```

期望：`200`，回显 `email` 已变为新地址，`isverified` 由 `true` 变 `false`，`createdat` / `apisecret` 保持不变（**是更新不是新建**）。

## 4. 关键判据：Welcome 信落到新地址

查收 `<ATTACKER_MAIL>`，应收到该平台的 Welcome / 账号开通信，内容包括：

- 登录账号 = 新 email；
- **Temporary Password**（系统新生成的，不是原口令）；
- OTP / 验证码（用于首次登录或后续重置）。

| 观测 | 结论 |
|---|---|
| 回显 email 变、createdat/apisecret 不变 | 命中「更新既有行」分支，不是新建 |
| 新邮箱收到含 Temporary Password 的 Welcome 信 | **凭据被重新签发到调用方指定地址** ⇒ 接管原语成立 |
| 同一 PUT 后 `isverified` true→false | 与同族锁死现象一致（两条结论并存，不冲突） |
| 新邮箱未收到任何邮件 | 该实例未开邮件通道，只到「锁死」层（见同族条目） |
| 收到的临时口令无法登录 / 未带 OTP | 视为半链，需继续验证 OTP 环节 |

## 5. 未打通的环节（必须如实标注）

本轮**只做到「临时口令 + OTP 落到新邮箱」**，以下三步未验证：

1. 用新 email + Temporary Password 调登录接口；
2. 过 OTP 校验；
3. 换到 Bearer 并读取钱包/订单等受保护数据。

因此结论是「**登录身份接管原语**」而非「已接管账号」。报告时不要写成已取得会话或已读到数据。

## 6. 阴性对照 / 证伪条件

- 若改 email 后新邮箱**没有**收到任何含口令的邮件 ⇒ 本条的接管路径不成立（退化为锁死）。
- 若 Welcome 信里的临时口令只用于「设置口令的链接」而不含可登录凭据 ⇒ 结论降级为「账号激活信泄露」。
- 若 PUT 对不存在的 userID 才发信、对已存在行不发信 ⇒ 说明是新建分支，需重新确认分支判定（用 createdat/apisecret 是否变化来区分）。

## 7. 失败时的常见原因

1. **userID 拼错或用了 email 作主键**：会走新建分支（createdat/apisecret 全变），得到完全不同结论。
2. **漏 `storeId` 头**：直接 401/403，看不到更新行为。
3. **对真实客户账号操作**：真实邮件会被发到客户邮箱，属超范围影响 —— 只用自持账号。
4. **邮件被判垃圾/延迟**：Welcome 信常被网关拦，先查垃圾箱与目标域 MX 日志，别急着判「没发信」。
5. **改了 role/associatedDpID 一起提交**：可能触发额外副作用（另有条目：role 字段无白名单会静默清空 dpId），复现本条时应**只改 email**，其余字段原值回填。
6. **走代理**：响应被改写，200 可能变 500，全部阴性作废。

## 8. 影响与处置

- 影响：任何能调该写面的高权账号，可把任意既有 DP 的登录名改到自己控制的邮箱，并让平台把**新临时口令 + OTP** 寄过来 ⇒ 在不接触原凭据的情况下接管该 DP 的登录身份。
- 前提是已持有高权 Bearer，因此不构成从零到高权的提权链；但它把「高权写面」升级为「可稳定接管下游商户账号」。
- 处置建议：改 email 必须走二次确认（向**原**邮箱发确认链接），新邮箱只做「待验证」不即时生效；Welcome/临时口令信不得在管理员改邮箱流程中自动触发；`isverified` 与登录名变更解耦；对 `PUT /v1/users/b2b` 的字段级审计（谁改的、改前改后、是否触发凭据重签）。