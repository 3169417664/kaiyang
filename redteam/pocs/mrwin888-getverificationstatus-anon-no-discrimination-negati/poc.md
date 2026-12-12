# /users/getVerificationStatus：匿名可读但零区分度、零写能力的假阳性面（negative）

> 结论先行：**这条路线不通，不要再投入。** 匿名可调成立，但接口是"永远回 status:0"的空壳，
> 既不能枚举用户，也不能改核验状态，与"自建账号余额增加并落到可提现"主线无连接点。

## 一、面在哪

`POST /api/v1/index.php`（module 参数路由网关）存在一条白名单模块：

```
module=/users/getVerificationStatus&merchantId=<mid>&mobile=<msisdn>[&trackingCode=<x>]
```

零凭据、零 captcha 即返回 `SUCCESS`；单数镜像 `/user/getVerificationStatus` 同一实现。
该模块不进入鉴权分派层（假 token 也不回 108B `Invalid Access!`），属于 module 白名单收录错误。

## 二、匿名可读（唯一成立的部分）

```http
POST /api/v1/index.php HTTP/1.1
Host: <target>
Content-Type: application/x-www-form-urlencoded

module=/users/getVerificationStatus&merchantId=<mid>&mobile=601165195035
```

```
HTTP 200 / 93B
{"status":"SUCCESS","data":{"status":0},"timestamp":"...","runTime":35}
```

## 三、核心证伪：status 恒 0，不构成 oracle

同参数把 mobile 逐个替换为**真实在跑的号码**，响应与随机对照组**逐字节相同**：

| mobile 来源 | 期望（若构成 oracle） | 实测 |
|---|---|---|
| 客服号池号码 | status=1 或不同档位 | 93B `status:0` |
| 真实 PENDING 入金单手机号 | 非 0 | 93B `status:0` |
| 平台真实出入金流水号 ×2 | 非 0 | 93B `status:0` |
| 首页 `tel:` 链接号码 | 非 0 | 93B `status:0` |
| 租户 CMS 页面内号码 | 非 0 | 93B `status:0` |
| 随机对照组 | 0 | 93B `status:0` |

跨租户同批（多个 merchantId）在合法号码格式下同样恒 0，**非零 status 一次未出现**。
⇒ "可按手机号查询实名/短信核验状态"在实际利用层不成立。

## 四、无写分支

1. 同一模块叠加 10 个写语义参数（`status=1`、`verified=1`、`verify=1`、`setStatus=1`、`update=1`、
   `otp=123456`、`code=123456`、`verificationCode=123456`、`type=1`、`fs=1`）→ 全部 93B `status:0`，零差异。
2. 写语义兄弟名全部 `108B {"message":"Invalid Action!"}`（未注册）：
   `/users/setVerificationStatus`、`/users/updateVerificationStatus`、`/users/verifyStatus`、
   `/users/setMobileStatus`、`/users/updateMobile`、`/users/bindMobile`、`/users/verifyMobile`、`/users/verifyMobileCode`。

## 五、无注入 / 无 IDOR

- `mobile` 8 个注入变体（`'`、`' AND 1=1-- -`、`' AND 1=2-- -`、`" AND "1"="1`、`) OR (1=1`、`'||'1`、
  `AND SLEEP(3)`、`;SELECT 1`）**全部**落 `111B {"message":"Invalid Mobile No."}`，与普通非法格式同档，无布尔/时间差分。
- `merchantId` 6 变体（`<mid> OR 1=1`、`<mid>'`、`<mid>,<other>`、`<mid>.0`、`-1`、`<mid>%00`）→ 均 110B `Invalid Merchant.`。
- 带真实会话时换他人 `accessId` → 一律 `108B Invalid Access!`，与 token 强绑定，无水平越权。

## 六、同批两个"已注册受保护动作"的定性（顺手排掉）

- `/member/register`：匿名与带普通会员真 token **均** 108B `Invalid Access!` → 需更高权限，不是可注册入口。
- `/users/tracking`：匿名 108B `Invalid Access!`；带真 token 回 `Invalid Tracking Code.`，
  `trackingCode` 11 组变体全部该档，零数据。

## 七、复用时怎么快速判死（4 步）

1. **区分度**：同一 module 打 3–5 个已知真实值 + 1 个随机值，若响应逐字节相同 → 不是 oracle，收手。
2. **写分支**：叠加写语义参数，若响应逐字节不变 → 无写面。
3. **兄弟名**：猜 8–10 个写语义 module 名，若统一回 "Invalid Action!" → 未注册。
4. **注入/IDOR**：注入落格式校验档且无延迟、换 accessId 回 "Invalid Access!" → 两个面都封死。

## 八、常见误判原因

| 现象 | 原因 |
|---|---|
| 回 108B `Invalid Action!` | 用了 JSON body（该网关只认 form-urlencoded） |
| 回 110B `Invalid Merchant.` | merchantId 不合法或不属于该 Host 的租户 |
| 回 111B `Invalid Mobile No.` | 号码不满足该租户 Region 的格式规则（不同 merchantId 格式要求不同） |
| 看到 `SUCCESS` 就以为读到了数据 | `data` 里只有一个常量 0，必须做区分度对照才算数 |

## 九、与其它条目的关系

- 同任务的正向产出在跨租户 CMS 读取面（可提纯运营网络/推荐码），本条是该方向的**边界补充**：
  该 module 白名单里确实有匿名可读项，但不是所有匿名可读项都有利用价值。