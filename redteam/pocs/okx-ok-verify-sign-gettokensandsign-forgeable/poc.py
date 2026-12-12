# OKX 白标/镜像交易所 `Ok-Verify-*` 验签头：零秘密客户端签名（可匿名离线伪造）

## 0. 适用面 / 前置
- 目标形态：OKX 体系白标或镜像交易所（SSR 前端 + `static.okx.com/cdn/assets/okfe/util/ont/<ver>/ont.js`），网关对 `/priapi/*` 做 `Ok-Verify-*` 验签。
- 前置条件：**无需任何账号 / Cookie / Token / 设备**；只需能读到公开的 `ont.js`（版本会随构建轮换，本算法对应 **5.8.77**）。
- 判定锚点（命中即说明打到了验签层）：缺头时
  `400 / Content-Length: 70 / {"msg":"Request header 'OK-VERIFY-SIGN' can't be empty.","code":50113}`，
  响应头带 `X-Nft-Trace-Id: <uuid>`、`b-locale: en_US`、`X-BrokerID: 0`。
- 核心结论：三个头全部由**客户端自生成**，密钥的熵源就是客户端自己造的 token，服务端不存在独立 secret → 任何匿名者都能对任何 `needSign` 端点伪造通过验签层。

## 1. 算法（ont.js 5.8.77 `Vo.getTokenAndSign`，offset 125658 逐行还原）

反混淆方式：bundle 内 Bo/Mo 字符串表 rot=24、基址 425，node 求值收敛 30 元素后逐行读。
（`La()`，offset 165854，在 `ontConfig.needSign === true` 时把三头写进请求。）

```
1) token = crypto.randomUUID()          # 降级 (new Date).getTime()；纯客户端生成，无服务端下发
2) u = SHA256(utf8(token)) 取 hex       # 64 位小写 hex（Array.from(bytes).map(b=>b.toString(16).padStart(2,"0")).join("")）
3) ts  = Date.now()                     # 毫秒
   l = floor(ts/1000)
   f = floor(l/600) % 32                # 10 分钟窗
   d = floor(l/3600) % 32               # 1 小时窗
4) key r（32 字符）:
   for p = 0..31:  r += u[(f + (d + p) * p) % 32]     # 只用到 u 的前 32 个 hex 字符
5) 签名对象 message:
   GET              -> url.replace("?", "")            # 含 query、去掉 "?" 本身
   POST/PUT/PATCH   -> url.split("?")[0] + fetchConfig.body
   FormData         -> path + "{k=v,k=v}"
6) sign = base64( HMAC-SHA256( key = r , message ) )
7) 头：
   Ok-Verify-Token: <token>
   Ok-Timestamp:    <ts 毫秒>
   Ok-Verify-Sign:  <sign>
```

`ontConfig` 实测取值（零密钥）：`{"bd":2000,"ahat":false,"mnt":{"bat":1000}}`；bundle 全文 `grep appKey|appId|ontToken` 零命中 —— 不存在任何共享密钥。

## 2. 复现脚本

```python
#!/usr/bin/env python3
# OKX okfe ont.js 5.8.77  Vo.getTokenAndSign 离线复算
import base64, hashlib, hmac, time, uuid

def ok_verify_headers(path, body="", ts_ms=None, token=None, method="POST"):
    token  = token  if token  is not None else str(uuid.uuid4())
    ts_ms  = ts_ms  if ts_ms  is not None else int(time.time() * 1000)
    sec    = ts_ms // 1000
    hexd   = hashlib.sha256(token.encode()).hexdigest()          # 64 hex
    f      = (sec // 600) % 32
    d      = (sec // 3600) % 32
    key    = ''.join(hexd[(f + (d + p) * p) % 32] for p in range(32))
    msg    = (path.replace("?", "")) if method == "GET" else (path.split("?")[0] + body)
    sign   = base64.b64encode(
                 hmac.new(key.encode(), msg.encode(), hashlib.sha256).digest()
             ).decode()
    return {"Ok-Verify-Token": token,
            "Ok-Timestamp": str(ts_ms),
            "Ok-Verify-Sign": sign}

if __name__ == "__main__":
    import json; print(json.dumps(ok_verify_headers("/priapi/v1/dapp/ref/checkInviter", "{}")))
```

## 3. 四步判据（正反 oracle，缺一即误判）

| # | 请求 | 期望 | 含义 |
|---|---|---|---|
| S1 | POST `<path>`，`Content-Type: application/json`，body `{}`，**不带** Ok-Verify-* | `400 / 70B / {"msg":"Request header 'OK-VERIFY-SIGN' can't be empty.","code":50113}`，sha16 `08d34f43e49961de` | 验签层在位、未漂移 |
| S2 | 同上 + 按 §2 生成三头（签名对象 = `path + body`） | `400 / 104B / {"code":-1,"data":{},"detailMsg":"","error_code":"-1","error_message":"bad request","msg":"bad request"}`，sha16 `02d0b5f48849482f` | **50113 消失 = 验签层被穿过** |
| S3 | 同算法但签名对象只取 pathname（**丢掉 body**） | `400 / 43B / {"msg":"Invalid Verify Sign!","code":50113}`，sha16 `f7ecec67096cb223` | 服务端做**真实 HMAC 校验**（不是"头存在性"检查），且反证签名对象含 body |
| S4 | 换新 uuid4 + 新时间戳 + 换成真实业务 body 重放 | 与 S2 逐字节同 sha16 | 排除偶然；且说明过层后的响应与 body 内容无关 |

补充实测（同轮）：
- `Ok-Verify-Token` 传任意字符串（如 `"abc"`）同样过闸 → token **不需要服务端下发**。
- `Ok-Verify-Token` 传空串 → `400 / 71B / {"msg":"Request header 'OK-VERIFY-TOKEN' can't be empty.","code":50113}`（第三个可区分态）。
- 时间戳偏离 1 小时（过去 / 未来）→ 43B `Invalid Verify Sign!`，说明存在时间窗，但窗口内可任意伪造。

## 4. 更有价值的落点：验签层之后业务层真实可达

以下家族此前被 50113 封板，实测伪造三头后直接进业务层：

```
POST /priapi/v6/dx/trade/multi/calldata
POST /priapi/v6/dx/trade/multi/broadcast
POST /priapi/v6/dx/trade/multi/marketQuoteAndCalldata
body {}
基线（无头）：400 / 51B / {"msg":"incorrect request parameters","code":50113}
伪造后：      200 / 132~154B / code:100 业务层缺参
              "Quote ID cannot be blank"
              "User wallet address cannot be blank"
              "To token address cannot be blank"
```

即：**验签层只是第一道门，穿过之后是 Spring 参数绑定层**，参数补齐即可能触达 multi 交易/广播链路（本任务未继续补齐，未验证写面）。

对照：`/priapi/v1/dapp/ref/checkInviter` 过层后落 OKX 官方统一 104B 信封（`www.okx.com` 同路径 A/B 同样由 70B 翻 104B，逐字节同 sha），无业务数据 —— 这是**官方上游通用响应**，不是镜像站私有逻辑，且该 104B 与 body 无关。

## 5. 影响边界（不夸大）

- 绕过的是 `Ok-Verify` **验签这一层安全控制**；其后若还有会话/授权校验（如 7002），仍然拦得住。
- 本条不对「业务层缺参」作进一步利用声明：`code:100` 只是参数绑定错误，不等于可建单/可动资金。
- 价值在于：凡挂 `ontConfig.needSign=true` 的端点，验签头均可匿名伪造；任何以 50113 作为「不可达/封板」依据的历史结论都应重测。

## 6. 失败模式（常见假阴性）

| 现象 | 原因 |
|---|---|
| 恒回 70B `OK-VERIFY-SIGN can't be empty` | 头没送到 / 名字拼错（注意是 `Ok-Verify-Sign`，非 `OK-Verify-Sign` 亦可，实测两种大小写均认）/ 打到了别的上游 |
| 恒回 43B `Invalid Verify Sign!` | ① 签名对象漏了 body（最常见）；② 时间戳超窗；③ 用 raw token 或整串 SHA256 当 key（实测同形）；④ ont.js 版本升级、置换公式或窗口参数变了 → 重新还原 bundle |
| 恒回 71B `OK-VERIFY-TOKEN can't be empty` | token 头给了空串 |
| 响应长度莫名变化 / TLS EOF / 000 | 走了 mitm 或平台代理 → 必须 `--noproxy '*'` 直连 |
| 404 `{"code":404,...}` | 路径版本不对（例如 `v1/dx/market/v2/address/collect/batch` 不存在，v2 才挂） |

## 7. 与既有条目的关系（重要）

- **kb#29336（阴性）** 曾判定：dapp/ref 全族 400/104B、「needJwtSign 出现 52 次全在通用 axios 包装器未绑定 → 无法离线还原该族签名头」「缺参驱动也打不进 → 封板」。**本条推翻该封板依据**：50113 是可被伪造穿过的验签层，104B 是穿层之后的官方上游响应；「无法离线还原签名头」不成立（本算法即还原结果）。
- **kb#29267** 讲的是 `X-Fptoken / X-Fptoken-Signature` 设备指纹头（ES256 + 自建 P-256），与本条 `Ok-Verify-*`（HMAC-SHA256）是**两套独立头**，不要混用。
- **kb#29243 / kb#29091 / kb#29027** 是同一白标站其他门（地址簿零凭据读、pre-login-info 设备门、X-Site-Info 头）的结论，与本条互补。

## 8. 证据落盘

`/root/artex/data/tasks/227/i143385/`
- `probe1_results.json`（S1/S2/S3）、`probe2_s4.json`（S4）
- `reverify/replay_results.json`（r1–r8：基线/正确/仅path/随机签名/naive key/业务body/兄弟端点）
- `reverify/replay2_results.json`（p1–p7：时间窗 ±1h、任意 token、空 body、业务 body、GET 变体）
- `reverify/replay3_results.json`（q1–q9：www.okx.com A/B、collect/batch、v1 callData、浏览器式头集）
- `reverify/replay4_results.json`（v1–v11：v6 dx/trade/multi 三端伪造前后对照 + 空 token）