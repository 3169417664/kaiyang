# GET /v1/user/rewards-info 零鉴权隐式建号（未认证写用户库）

实测：api.dzap.io（DZap swap/bridge 聚合器用户服务），2026-11-12，task#233。
同族条目：kb#28527（POST /v1/user/login 的 referralCode 零鉴权绑定，其中把「rewards-info 会隐式建号」
记为前置陷阱）。本条把它单列为**未认证写库**缺陷，并补两次独立样本 + history 对照组。

## 1. 结论

`GET /v1/user/rewards-info?account=<任意未注册 EVM 地址>&chainType=evm` 在**完全无认证**的情况下，
对该地址执行隐式 upsert（建号）：直接返回完整用户档案（referralCode / tier / chests 等），
且随后 `POST /v1/user/login` 返回 `User logged in successfully`、`createdAt` 精确等于那次 GET 的时刻、
`updatedAt == createdAt`。两次独立样本复现。

## 2. 前置条件

- 零账号 / 零 token / 零 `x-api-key` / 零 Cookie / 零钱包签名。
- 一个**从未在此 API 出现过**的 EVM 地址：
  `python3 -c "import secrets;print('0x'+secrets.token_hex(20))"`
  （必须全新：任何先前的 GET/login 都会把地址变成「已存在」，后续判读全部失效）
- 直连 `--noproxy '*'`；该 API 域走本地 mitm 代理常见 CONNECT 502，可用 `env -u *_proxy`。
- 路由限速：`x-ratelimit-limit: 5` / `window: 60`；429 体 `{"error":"Rate limit exceeded","retryAfter":60}`，
  按 retryAfter sleep 60~70 退避，不要连发。

## 3. 复现（判据必须靠 login 回读，不能只看 GET 的 200）

```bash
B='https://api.dzap.io'
X="0x$(python3 -c 'import secrets;print(secrets.token_hex(20))')"
J='Content-Type: application/json'

# 0) 记录时刻 T（脚本化时可用 date -u +%FT%T.%3NZ）
# 1) 单发 GET：不带任何认证头
curl -sS --noproxy '*' "$B/v1/user/rewards-info?account=$X&chainType=evm"
#    → 200，约 5964B，body 含 "referral":{"code":"<X 的码>","refereeTxns":0,"referredUsers":0}

# 2) 数秒后 login（同一地址）
curl -sS --noproxy '*' -X POST "$B/v1/user/login" -H "$J" \
  -d "{\"account\":\"$X\",\"chainType\":\"evm\"}"
#    → 200 {"status":"success","message":"User logged in successfully",
#           "user":{"referralCode":"...","createdAt":"<≈T>","updatedAt":"<==createdAt>"}}
#    message=logged in（非 created）+ createdAt≈T ⇒ 账号是上一步 GET 建的
```

## 4. 判据

| 观察 | 含义 |
|---|---|
| GET 返回 200 + 完整档案（含 referralCode） | 读 + 隐式建号同时发生（必要非充分） |
| 随后 login → `User logged in successfully` | 账号已存在（若由 login 建号应返回 `User created successfully`） |
| `createdAt` ≈ 首次 GET 时刻，且 `updatedAt == createdAt` | **决定性**：记录创建于 GET，login 未改动 |
| 换第二个全新地址重复 → 同上 | 排除偶发 |

## 5. 对照组（证明建号副作用是 rewards-info 独有）

- `GET /v1/user/history?account=<X4>,<X5>&limit=3&offset=0` → 200，`totalPages=0`、`data=[]`（不建号）
- 随后 login X4 / X5 → `User created successfully`，`createdAt` = login 时刻（≠ history GET 时刻）
- ⇒ 只有 rewards-info 的查询路径带写副作用；history 是纯查询（顺带说明它接受逗号多地址）。

## 6. 影响与边界

- **成立**：未认证者可零成本批量向用户库写入账号记录、分配 referralCode。
  受 5 req/60s 限速，但可长期慢速累积（单 IP 每天上限约 7200 次，需换出口/降速）。
- **成立（更实际的一条）**：**首建即锁定推荐绑定** —— 同族结论已证实 `referralCode` 只在首次创建时生效；
  攻击者可先对所有想抢的地址发一次 GET，令其永久失去被他人推荐绑定的能力（抢绑/反绑），
  并同时占用这些地址在平台侧的账号身份。
- **不成立 / 不要声称**：不返回他人数据；不能改已存在用户的推荐关系；不涉及资金；
  本条未测 SQLi / 注入面（`chainType` 只按枚举值使用，未见异常），不要外推。
- 定级 medium：未认证写 + 用户库污染 + 业务关系不可逆。

## 7. 常见坑 / 假阴性

1. **只用 GET 的 200 判定** → 无法区分「只读」与「已建号」；必须 login 回读 `createdAt`。
2. **用先 GET 过的地址复测** → 永远看到 logged in，误判「所有地址都已存在」。
3. **连发触发 429** → 误判封禁；按 `retryAfter` 退避即可恢复。
4. **走本地 mitm 代理** → 该 API 域常 CONNECT 502；`env -u *_proxy` 或 `--noproxy '*'`。
5. **把本条与 kb#28527 混为一条**：那条是 login 的 referralCode **绑定写入**（业务逻辑）；
  本条是 GET 的**隐式建号**（未认证写库），端点、触发方式与影响都不同，可同时成立。