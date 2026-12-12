# cryptocrops.net farm 安全检查点（hCaptcha）打码绕过

## 结论

farm 的安全检查点（`/api/farm-checkpoint/*`）是 `/api/farm/sell`、`/api/farm/sell-all`、
`/api/farm/plant`、`/api/farm/harvest` 等**所有写操作**的统一门禁。服务端对验证结果只做
「hCaptcha token 是否有效」的单点判定，不绑定来源 IP / UA / 会话指纹 / 求解耗时，因此
第三方打码服务解出的 token 与真人 token 等价。

叠加另一条独立事实：`farm-browser-v1` 客户端签名要求本地生成 ECDSA P-256 密钥即可，
**服务端没有公钥注册/绑定步骤，照单接受任何新生成的密钥**。所以「签名 + 人机校验」这两道
客户端门槛都可在纯脚本里伪造，farm 写操作无需真实浏览器。

边界：本条只是解除 farm 写操作门禁，不等于资金到账；本条验证到「检查点 required=false」
为止。

## 前置条件

- 一个有效玩家会话 Cookie：`cc_session_v1=<session>`（任一正常注册/登录账号即可）。
- 本地 ECDSA P-256 密钥对（`cryptography` / `ecdsa` 均可自生成，无需与站点交互注册）。
- 2captcha 或同类 hCaptcha 打码服务账号（本次实测约 $0.001/次）。
- 请求头需带 `Origin: https://cryptocrops.net`。

## 步骤 0：确认门禁存在（负向对照）

签名后直接打写操作：

```
POST /api/farm/sell HTTP/1.1
Host: cryptocrops.net
Cookie: cc_session_v1=<REDACTED>
Origin: https://cryptocrops.net
Content-Type: application/json
X-Farm-Key: <b64url(65B 非压缩公钥)>
X-Farm-Proof: <b64url(r||s 64B)>
X-Farm-Time: <unix_ms>
X-Farm-Counter: <单调计数>
X-Farm-Epoch: <epoch>

{"idempotency_key":"<uuid>","seed_id":"radish","quantity":1}
```

回显：

```
403 {"error":"FARM_CHECKPOINT_REQUIRED","message":"Complete the security check on My Farm to continue."}
```

判据：未签名同请求同样是 403 `FARM_CHECKPOINT_REQUIRED`（而不是签名错误），说明
checkpoint 校验发生在签名校验之前，检查点才是当前真正的阻碍。

## 步骤 1：读取检查点配置（零成本）

```
GET /api/bootstrap
Cookie: cc_session_v1=<REDACTED>
Origin: https://cryptocrops.net
Accept: application/json
```

关键字段：

```json
{
  "security": {
    "farm_checkpoint_enabled": true,
    "provider": "hcaptcha",
    "site_key": "5d868a7a-6596-41b0-bf6a-725ef2bc5210"
  },
  "farm": {
    "farm_checkpoint": {"required": true, "required_since": 1794330711992}
  }
}
```

判据：`farm_checkpoint_enabled=true` 且 `provider=hcaptcha` ⇒ 门禁是公开 sitekey 的
hCaptcha，可直接送打码。`required_since` 后面 verify 要用，记下来。

## 步骤 2：签名实现（farm-browser-v1）

从 `GET /farm-browser.js?v=20261109-storage-key` 还原出的签名契约：

```
message = JSON.stringify([
  "farm-browser-v1",
  origin,                      # "https://cryptocrops.net"
  method,                      # "POST"
  pathname + search,           # "/api/farm-checkpoint/verify"
  sha256_hex(body),            # 请求体原始字节的 sha256 十六进制小写
  at,                          # unix 毫秒
  counter,                     # 单调递增值，逐请求 +1
  epoch
])
signature = base64url( ECDSA-SHA256(priv, message) 的原始 r||s，各 32 字节 )
```

头部映射：`X-Farm-Key`=base64url(65 字节非压缩公钥 `04||X||Y`)、`X-Farm-Proof`=signature、
`X-Farm-Time`=at、`X-Farm-Counter`=counter、`X-Farm-Epoch`=epoch。

参考实现（Python，按实测契约还原）：

```python
import base64, hashlib, json, time
from cryptography.hazmat.primitives.asymmetric import ec
from cryptography.hazmat.primitives import hashes

def b64u(b): return base64.urlsafe_b64encode(b).rstrip(b"=").decode()

class FarmSigner:
    def __init__(self, origin):
        self.origin = origin
        self.counter = 0
        self.epoch = 1
        self.priv = ec.generate_private_key(ec.SECP256R1())   # 本地生成即可
        nums = self.priv.public_key().public_numbers()
        self.pub = b"\x04" + nums.x.to_bytes(32, "big") + nums.y.to_bytes(32, "big")

    def headers(self, method, path_qs, body: str):
        self.counter += 1
        at = int(time.time() * 1000)
        msg = json.dumps(["farm-browser-v1", self.origin, method, path_qs,
                          hashlib.sha256(body.encode()).hexdigest(),
                          at, self.counter, self.epoch],
                         separators=(",", ":"))
        der = self.priv.sign(msg.encode(), ec.ECDSA(hashes.SHA256()))
        # DER -> raw r||s
        from cryptography.hazmat.primitives.asymmetric.utils import decode_dss_signature
        r, s = decode_dss_signature(der)
        raw = r.to_bytes(32, "big") + s.to_bytes(32, "big")
        return {"X-Farm-Key": b64u(self.pub), "X-Farm-Proof": b64u(raw),
                "X-Farm-Time": str(at), "X-Farm-Counter": str(self.counter),
                "X-Farm-Epoch": str(self.epoch)}
```

注意：`json.dumps(..., separators=(",", ":"))` 必须与 JS 的 `JSON.stringify` 字节一致；
sha256 取的是**最终发送的 body 原文字节**，body 字符串要原样复用，不能签名后再重新序列化。

## 步骤 3：取挑战票据

```
POST /api/farm-checkpoint/challenge
Cookie: cc_session_v1=<REDACTED>
Origin: https://cryptocrops.net
Content-Type: application/json
X-Farm-*: <本地 P-256 签名>

{"attempt_id":"<uuid>"}
```

回显（节选）：

```json
{
  "image": "data:image/png;base64,...",
  "captcha_ticket": "eyJ2Ijox...",
  "digits": 3,
  "captcha": {
    "provider": "hcaptcha",
    "site_key": "5d868a7a-6596-41b0-bf6a-725ef2bc5210",
    "ticket": "WzE3OTQzMzMxMTA5Mjgs...",
    "expires_at": 1794333304877
  },
  "checkpoint": {"required": true, "required_since": 1794330711992}
}
```

要点：`image` + `digits` 是**干扰项/侧信道**（见失败原因）；真正需要的是
`captcha_ticket`、`captcha.site_key`、`checkpoint.required_since`。

## 步骤 4：打码求解

```
2captcha: method=hcaptcha
          sitekey=5d868a7a-6596-41b0-bf6a-725ef2bc5210
          pageurl=https://cryptocrops.net/farm/
```

返回 hCaptcha token（`P1_...` 或以长 base64 串形式）。token 一次性，约几分钟有效，
每次 verify 都要重新求。

## 步骤 5：提交验证（绕过成功判据）

```
POST /api/farm-checkpoint/verify
Cookie: cc_session_v1=<REDACTED>
Origin: https://cryptocrops.net
Content-Type: application/json
X-Farm-*: <本地 P-256 签名，pathname 用 /api/farm-checkpoint/verify>

{"attempt_id":"<与 challenge 同一个 uuid>","required_since":1794330711992,
 "captcha_token":"<solved hCaptcha token>","captcha_ticket":"eyJ2Ijox..."}
```

回显：

```json
{"verified":true,
 "checkpoint":{"required":false,"next_challenge_at":1794335077866,
               "required_since":null,"last_verified_at":1794333161400}}
```

判据：`verified=true` 且 `checkpoint.required=false` ⇒ 检查点被清除。此后同一会话内
`/api/farm/sell`、`/api/farm/sell-all`、`/api/farm/plant`、`/api/farm/harvest` 不再返回
`FARM_CHECKPOINT_REQUIRED`，写操作可完全脚本化。

## 失败时的常见原因

| 现象 | 原因 |
|---|---|
| 任何请求都 401/403 且无 `FARM_CHECKPOINT_REQUIRED` | 会话 Cookie 失效，重新登录取 `cc_session_v1` |
| challenge/verify 返回签名错误（非 checkpoint 错误） | message 拼接与浏览器不一致：JSON 分隔符有空格、path 带了 query、sha256 用的不是发送原文 |
| verify 403 `FARM_CHECKPOINT_FAILED`（用图片答案） | **图片路径本身无效**：160x64 三位数字图（ddddocr 解 313、2captcha image 解 453）配 `captcha_ticket` 或 `captcha.ticket` 提交均被拒，服务端只认 hCaptcha token |
| verify 403 `FARM_CHECKPOINT_FAILED`（用 hCaptcha token） | ticket 过期（`captcha.expires_at`）、token 已被用过、`required_since` 未原样回传、或 attempt_id 与 challenge 不一致 |
| challenge 429 | 同一会话/出口短时间挑战过多，降频或换会话 |
| 检查点过了但写操作仍 403 | 写操作另有业务校验（seed 类型、quantity、库存、cooldown），不再是人机门禁问题 |

## 未验证 / 未完成

- 未走到资金落地：本次只验证到「farm 写操作门禁解除」，sell 之后的下游出金链路未跑通；
- 未测检查点复验周期（`next_challenge_at` 指向下一个挑战时间点，约 32 分钟后），
  即长时间脚本化需要按周期重新过检查点；
- 未验证 hCaptcha token 是否绑定 pageurl/行为（本次直接用 `/farm/` 求解即可通过）。
