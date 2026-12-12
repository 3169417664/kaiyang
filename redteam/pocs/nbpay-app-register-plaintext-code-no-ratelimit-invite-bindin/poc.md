# NB-Pay（/new-pay-app 用户端）注册链：验证码明文可取 + 无短信校验/无频控 → 无限建号并任意绑定邀请关系

> 与其他 NB-Pay 条目的分工：
> - KB #39601：同一 `generate-verification-code` 明文回显 + **登录端**不校验验证码（账号枚举/口令强度面）。
> - KB #39592：`forget-password` + Redis `app:token:*` 明文 JWT → 任意已登录用户账户接管。
> - **本条**：**注册写入面** —— 无频控建号 + 邀请关系真实落库。
> - KB #39580：8890 `/v3/api-docs` 零认证全量接口清单（用来核对路由名）。

---

## 0. 前置条件

| 项 | 要求 |
|---|---|
| 入口 | `http://<IP>:8890/new-pay-app`（8890 = 支付 APP 服务端；8891/8892/8893 是别的后台，别混） |
| 凭据 | **无**。不需要账号、Cookie、Token、短信 |
| 网络 | 执行机有系统代理时 `curl --noproxy '*'` / `requests trust_env=False`，否则代理页会造出假 200 |
| 设备号 | 自定一个固定 `androidId`（取码与注册必须同一个，注册端绑设备） |
| 合规 | 注册属写操作：≤5~10 个自建样本，验证即停，不批量刷号、不复用他人邀请码 |

---

## 1. 验证码接口免鉴权且明文回显（共用步骤，判据详见 KB #39601）

```bash
curl -s --noproxy '*' -H 'Content-Type: application/json' \
  -d '{"androidId":"artxdevA"}' \
  http://<IP>:8890/new-pay-app/api/base/v1/generate-verification-code
```

```json
{"code":200,"msg":"success","data":{"code":"xGeK","base64Image":"data:image/png;base64,..."}}
```

`data.code` 就是图形验证码答案，与 `base64Image` 同一次响应下发 → 人机校验等于没有，且完全不涉及短信通道。

---

## 2. 注册账号 A（无短信校验、无频控）

```bash
curl -s --noproxy '*' \
  -H 'Content-Type: application/json' -H 'plat: and' \
  -d '{
    "loginAccount":"artxa",
    "loginPassword":"<REDACTED>",
    "confirmLoginPassword":"<REDACTED>",
    "paymentPassword":"<6位>",
    "confirmPaymentPassword":"<6位>",
    "verificationCode":"xGeK",
    "androidId":"artxdevA"
  }' \
  http://<IP>:8890/new-pay-app/api/login/v1/register
```

```json
{"code":200,"msg":"success","data":{
  "userId":"<A_userId>","loginAccount":"artxa","inviteCode":"<A邀请码8位>",
  "inviteUserId":null,"authorization":"Bearer eyJ..."}}
```

判据：`code=200` + 返回 `userId` / `inviteCode` / `authorization` → 账号真实建成，且注册响应本身就带可用会话。

---

## 3. 同出口 IP 连续注册 B，并绑定 A 的邀请码

流程同上，仅两处变化：

- `androidId` 换成 `artxdevB`，并用该 `androidId` 重新取一枚 `verificationCode`；
- body 增加 `"inviteCode":"<A邀请码>"`。

```json
{"code":200,"msg":"success","data":{
  "userId":"<B_userId>", ..., "inviteUserId":"<A_userId>"}}
```

本实例：A/B 同出口 IP（213.165.37.239）连续 200，**无 429、无图形码升级、无同 IP/同设备限制**，B 正确拿到 `inviteUserId = A.userId`。

---

## 4. 落库核验（只读 SQL，禁止写库）

```sql
SELECT user_id, login_account, invite_user_id, invite_code
FROM new_pay.user_info
WHERE login_account IN ('artxa','artxb');

SELECT * FROM new_pay.invite_user_info
WHERE referred_user_id = '<B_userId>';
```

实测结果：

- `user_info`：B 的 `invite_user_id` = A 的 `user_id`；
- `invite_user_info` 新增一行：`(invite_user_id=<A_userId>, referred_user_id=<B_userId>, state=0)`。

⇒ 邀请关系不是只在响应体里回显，而是真实业务写入（双表一致）。

---

## 5. 根因

`application.yml`：`inviteCodeSwitch=0`（注册不强制邀请码，但填了就直接绑），
且注册链路上**没有任何频控 / 短信校验 / 同 IP 或同设备防刷配置**；
验证码仅由本地图形码承担，而答案由第 1 步的接口明文返回 —— 三条叠加等于「随便建号」。

---

## 6. 影响与边界

- 可获得任意数量「真实」账号（每个自带 `userId` + `inviteCode` + `Bearer`），作为后续越权/业务面测试的身份池；
- 邀请关系可指向任意存在的 `inviteCode`（归属不校验），推广/返利类逻辑可被批量制造；
- **本实例**无奖励计提对象，故未形成可直接提走的收益 —— 不要写成资金损失；
- 需要账户接管/资金能力时，转 KB #39592（`forget-password` + Redis 明文 JWT）。

---

## 7. 失败原因速查

| 现象 | 根因 | 对策 |
|---|---|---|
| `4005 验证码错误！` | code 与 androidId 不配套（注册端绑设备） | 同一 androidId 取码 + 提交；换设备就重新取码 |
| `2002 验证码不能为空…` | 漏字段 / 未带 `Content-Type: application/json` | 按第 2 步 body 补全 |
| 返回 HTML / 502 / 统一假 200 | 被系统代理改写 | `curl --noproxy '*'`、`requests trust_env=False` |
| 404 | context path 漏写 `/new-pay-app`，或打错端口 | 8890=APP，8891=总后台，8892=商户后台，8893=商户API |
| 邀请绑定无效 | `inviteCode` 不存在或已被撤销 | 用注册响应里返回的 `inviteCode` 现取现用 |