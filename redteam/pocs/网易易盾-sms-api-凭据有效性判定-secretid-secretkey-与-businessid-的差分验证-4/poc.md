# 网易易盾 SMS 凭据判定（secretId / secretKey / businessId）

## 适用
拿到一对易盾凭据（如运营台 SMS_CONFIG 的 `accessKey`=secretId、`secretKey`=secretKey，以及 `sign`/`tid`/`appId` 等字段）后，先判定：①密钥对真伪 ②businessId 是否匹配 ③是否具备发送能力。

## 签名算法（官方 v2）
- 端点：`POST https://sms.dun.163.com/v2/sendsms`，`Content-Type: application/x-www-form-urlencoded`
- 公共参数：`secretId`、`businessId`、`version=v2`、`timestamp`(13 位毫秒)、`nonce`(32 随机串)
- 私有参数：`mobile`、`params`(模板变量 JSON 字符串)、`paramType=json`、`templateId`
- `signature = md5(ASCII 升序 "key+value" 顺序拼接 + secretKey)`，32 位小写 hex
```python
import hashlib
def sign(p, skey):
    return hashlib.md5(("".join(k + str(p[k]) for k in sorted(p)) + skey).encode()).hexdigest()
```

## 判据矩阵（关键）
| 构造 | 期望 code | 含义 |
|---|---|---|
| 全参数 + 正确密钥 + 正确 businessId | 200 / 206 mobile error / 507 / 508 等 | 密钥与 businessId 均有效（206=手机号格式错，说明已过鉴权，未下发） |
| 同参数、错误 secretKey | 410 signature failure | 签名校验失败 |
| 无 signature | 410 signature failure | 同上 |
| 全参数、随机 secretId + 真实 secretKey | 405 param error | 未知 secretId 被当作参数异常（**不是** 410） |
| 正确密钥、缺 templateId 等必填参数 | 405 param error | 参数校验在签名校验之前 |
| 正确密钥、businessId 不被账号接受 | 401 forbidden | 签名已通过，business 校验失败 |

## 结论判读
- **405 不能作为“鉴权通过”的证据**：它在签名校验之前触发（未知 secretId、缺参数都回 405）。把 405 当“密钥有效”是常见误判。
- 只有出现 **同 businessId 下“正确密钥→401、错误密钥→410”** 的差分，才能断定 secretId 在易盾侧真实存在且 secretKey 正确（服务端必须用绑定密钥算出期望签名才会走到 business 校验）。
- 此时 401 即表示该 businessId 不属于/未开通在该 secretId 名下 → 发送能力为空；易盾其他产品（内容安全、号码认证）也各自需要 businessId，同样不可达。
- 若业务侧把 `sign` 字段直接当 businessId 传（很多国内 SaaS 的适配层这么映射），配置拷贝错账号就会出现“密钥真、发不出”的状态。

## 安全操作约束
- `mobile` 一律填非法号（如 `10000000000`）：所有失败分支都在真正下发之前，不产生短信与费用；严禁向真实号码实测。
- 请求间隔 ≥3s；单凭据 10~15 次调用足够定性，不要枚举 businessId（32 hex 不可枚举）。

## 交回规划者的结论口径
- 有效密钥对 + businessId 失配 = **有凭据、无资源、无影响**；仅在取得该 secretId 名下真实 businessId（易盾控制台）或能在平台自有出口重放（若账号配了 IP 白名单）时才值得重开。