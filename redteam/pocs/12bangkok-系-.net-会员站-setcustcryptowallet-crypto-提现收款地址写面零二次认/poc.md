## 机理
`/app_live.js` 中 `setCustCryptoWallet:G.mutation({query:G=>({url:"AccountStrict/SetCustCryptoWallet",method:"POST",data:G}), invalidatesTags:["ACCOUNT_GET_USER_CRYPTO_WALLET_INFO"]})`，调用点 `handleSetCustCryptoWallet` 只解构 `{address,network,nickName,currencyId}` 四键直投，前端不附任何 OTP/PIN/验证码字段。服务端仅校验会话有效性与地址字符串格式（`ec163 Invalid crypto wallet address.`），不要求再认证、不比对旧地址、不限制条数。

## 回读通道（容易漏）
该站 crypto 钱包 **没有独立的 GET 端点**。`SetCustCryptoWallet` 与 `GetSupportCryptoInfo` 共用 `ACCOUNT_GET_USER_CRYPTO_WALLET_INFO` 这个 RTK tag，但真正可回读的列表来自 `POST /api/Account/GetCustBankInfo` 响应中的 `data.uSDTDetail[]`（前端 `useManageCards` 消费 `usdtAddress/nickName/currencyId/network/currencyName/disabled/fileName`）。只看 tag 名会误判成"无读回面"。

## 实测判据（四档，同会话稳定可分）
| 请求 | status | len | errorCode | 含义 |
|---|---|---|---|---|
| 合法 0x+40hex | 200 | 161B | 0 `Update Successfully` | 绑定成功 |
| `address:"qa241x"` | 200 | 174B | 163 `Invalid crypto wallet address.` | 格式校验拒绝 |
| 省略 address | 200 | 269B | 9000 `System error...` | 缺必填键 |
| `address:{"x":1}` | 200 | 271B | 1 `Invalid Request.` | 类型绑定失败 |

四档 len/body 各不相同 ⇒ 端点真实执行校验与写入，不是降级桩/恒定成功回显。

## 回读长度阶梯（判断"到底落没落库"最直接的手段）
| 状态 | GetCustBankInfo 响应长度 | uSDTDetail |
|---|---|---|
| 写前基线 | 357B | `[]` |
| 写入 1 条 | 540B | 1 条（+183B） |
| 追加第 2 条 | 725B | 2 条（+185B） |

`usdtAddress` 必须与投递值**逐字节相同**、`network`/`currencyId` 对齐，才算真落库；只看 errorCode=0 会被恒定成功桩骗。

## 语义与持久性
- **append（追加）**：写第二、第三个地址后 `uSDTDetail` 变 2 条、3 条并存，原地址不被替换或清除。
- **network 被真实消费**：服务端按 network 自动生成 `fileName`（ERcontrol channel0→`usdt-ercontrol channel0.png`，TRcontrol channel0→`usdt-trcontrol channel0.png`），同一 `currencyId=96` 下 ERcontrol channel0 与 TRcontrol channel0 可并存。
- **跨会话持久**：重新 `SignInV2` 取得全新 `.EA` 双 Cookie 后回读仍为 2~3 条 ⇒ 落服务端账户对象，非会话内存/请求级回显。
- **响应头旁证**：`x-middleware-rewrite: http://membersite-bf-b1.api/api/AccountStrict/SetCustCryptoWallet?cb=...` 说明 Next.js 中间件把请求重写到了真实 .NET 后端，请求确实抵达业务层。

## 常见失败（按顺序排）
1. **301 → `*.uk` 备用域**：出口地域伪影，不是漏洞不存在。换能抵达应用层的出口（如 Tor socks5h）再试。
2. **401 / `errorCode 114`**：PerimeterX 挑战门；Cookie 一律用 `-c/-b` jar，不要手拼 `Set-Cookie`。
3. **200 但 `uSDTDetail` 不变**：先确认 `.EA` 会话真的有效（`SignInV2` 应 200/154B/ec0），再确认 `network`/`currencyId` 取自 `GetSupportCryptoInfo` 真值而非硬猜。
4. **全阴性**：走了 mitm 录制代理，响应被改写——该族必须直连（`trust_env=False` / `--noproxy '*'`）。
5. **ec163**：地址形态不对，需 `0x` + 40 位 hex；**ec9000**：请求体少键。

## 影响
与同站已证的银行卡写面（`SetCustBankInfo`/`DelCustBankInfo`）、电子钱包写面（`SetCustEWalletInfo`）构成同一族第 4 个零二次认证资金写面。叠加该站已证的「SSR 正文内联 `.EA.Private` 可完整复刻会话、会话不可吊销、持会话免旧口令改密」，任一泄露会话即可向受害者账户**追加**自控 USDT 提现地址，且因是追加（非替换）受害者不易察觉。

## 未测边界（空白非阴性）
- `network` 与地址形态的**跨链错配**（TRcontrol channel0 + 0x 地址）未测 —— 若服务端不校验匹配，可构造提现打错链的业务缺陷。
- BTC bech32 形态未投。
- 删除面：全 bundle 无 `DelCustCryptoWallet`，删除只能整号/客服处理，未知。
- 请求体无 custId 主体键（服务端按会话取主体），跨账户矩阵不适用。