## 用途
判定「活动领取/派奖」接口的客户端类型闸门（提示「仅支持 IOS 和 ANDROID」「请前往下载 APP」）是否只读客户端可控的 `x-channel` 请求头。若把 `x-channel` 从 `H5` 改成 `ANDROID`/`IOS` 即离开 500 闸门层、落到真实业务门槛层，则站点 APP 独占的活动限制对 Web 完全形同虚设。

## 前置条件
1. 任意会员账号的 `x-auth-token`（同站 `LIVE-MEMBER/noauth/register` 免验证码匿名注册即可拿 token 与 webPublicKey，见 kb#657；租户码 `x-tenant-code` 可从前端 chunk / getBaseConfig 取，见 kb#1117）。
2. 请求体必须按站点 SM2 公钥加密成密文体（`body = SM2(JSON)`），响应头会带 `response-encrypt: true`，需按同站 SM4 口径解。
3. 一个真实活动 `activityId`（+ 该活动下的 `ruleId`）。取法：活动列表接口 / 前端 bundle 里的活动配置。
4. 验证者完全控制请求头——Web 端页面自己就能发 `x-channel: ANDROID`，不需要任何 APP/模拟器/设备指纹。

## 复现步骤（照抄）
```text
# 基线 A：只带 activityId（不带 ruleId）——先确认打到的是真活动
POST /clientapi/LIVE-ACTIVITY/activity/new/takeReward/v2 HTTP/1.1
Host: <target>
x-tenant-code: <tenant>
x-channel: H5
x-auth-token: <token>
Content-Type: application/json;charset=UTF-8

<SM2({"activityId":"<activityId>"})>
→ 200 enc:true {"success":false,"code":"10128","msg":"活动奖励已失效，请联系客服"}
#   码 10128 说明 activityId 真实存在但奖励已过期/当前不可领；换一个在期活动继续

# 基线 B：H5 + ruleId —— 客户端类型闸门自证
POST 同上，x-channel: H5
<SM2({"activityId":"<activityId>","ruleId":"<ruleId>"})>
→ 200 enc:true {"success":false,"code":"500","msg":"当前仅支持IOS和ANDROID可领，请前往下载","retry":true}

# 主判据：只改 x-channel（app-info 同步改 os，保持其余字节一致）
POST 同上，x-channel: ANDROID
app-info: {"os":"Android","channel":"ZH9B","clientVersion":"3.2.1","deviceId":"H5|and1234567890abcdef"}
<SM2({"activityId":"<activityId>","ruleId":"<ruleId>"})>
→ 200 enc:true {"success":false,"code":"400","msg":"今日最低充值金额大于等于50.00才能参与哦！"}
#   ← 已越过 500 客户端类型层，落到活动级真实充值门槛

POST 同上，x-channel: IOS   → 同样 400（同上文案）

# 阴性对照：x-channel: APP
POST 同上，x-channel: APP   → 仍 500 {"code":"500","msg":"当前仅支持IOS和ANDROID可领，请前往下载"}
#   说明判定比对的是 ANDROID/IOS 两个字面值，不是「任意非 H5 值都放行」
```

复测要点：四个变体必须**同一 activityId/ruleId、同一请求体密文、只改头**，间隔 ≥2s，每档至少 2 轮，确保 500→400 的跃迁可复现而非抖动。

## 判据
- **成立**：`x-channel: H5` → 500「仅支持 IOS/ANDROID」；`x-channel: ANDROID`（或 IOS）→ 400 业务门槛文案；两档响应码/文案稳定可分；`x-channel: APP` 仍 500（证明是字面值白名单而非「非 H5 即放行」）。
- **证伪条件**：改 ANDROID/IOS 后仍回 500「仅支持IOS和ANDROID」→ 该结论不成立（说明闸门取的是设备指纹/app-info 签名等其他判据）。
- **影响边界（不超卖）**：越过 500 层后只剩活动自身的真实门槛（本例 `minTodayRecharge` 要求当日充值 ≥50.00），**未产生任何派奖**。判资金零变化：`GET /clientapi/LIVE-ACCOUNT/getAccount` 六源（balance/sumRecharge/sumRechargeTimes/sumReward/sumActivity/sumOperatorAdd/sumOperatorSubtract）全为 `0.000`；`POST /clientapi/LIVE-ACCOUNT/pageAccountAwardChange {"currentPage":1,"pageSize":20}` → `{"totalAmount":"0.000","billList":[]}`。因此这条只是「客户端类型限制形同虚设」的访问控制缺陷，**不能当作入金/派奖证明**。

## 失败/误判的常见原因
- **一直 500 或 302**：缺 `x-tenant-code`、缺 `x-auth-token`、或 `app-info` 不是合法 JSON（缺 app-info 常直接 302/空体）。
- **body 未加密 / 加密用了错公钥**：本站要求 `body=SM2(JSON)`；明文 JSON 会被网关或业务层直接拒。SM2 实现在同任务 i32254/sm2.py 可复用。
- **只带 activityId 得 10128**：不是接口坏了，而是该活动奖励已失效；换在期活动 + 带 `ruleId` 再试。
- **把 400「今日最低充值…」当成失败**：它恰恰是成功的判据——说明已越过客户端类型层，只是被真实充值门槛挡住。
- **用 `x-channel: APP` 当正控**：会仍回 500，别误判为「绕过失败」；正控应是 ANDROID/IOS 两档。
- **响应乱码**：响应头 `response-encrypt: true` 时正文是 SM4 密文，需按同站口径解密后再比对文案。