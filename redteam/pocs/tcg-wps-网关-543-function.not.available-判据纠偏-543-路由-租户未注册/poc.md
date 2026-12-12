# TCG /wps 网关 `#543 function.not.available` 判据纠偏（含歧义声明）

## 一句话

`x-error-code: function.not.available`（HTTP 400 / 128B，归一化后 body sha `2c0ec63220767486`）**不能单发定档**。它至少可能来自四个来源：relay 方法名未注册、`Merchant` 租户码未注册、该方法不挂模块分派、或模块闸在会话之后才判。**必须做「同轮真实方法 anchor + 会话态」双层复核**，否则会误封盘。

## 实测控制组（www.88tvb.win，2026-11-12）

同前缀 `/wps/relay/`、同 `Merchant: 88tvbhkdf1`、同 `Device: web`/`Language: CN`、同空体 `{}`、同 POST。零凭据。

| # | 方法名 | 状态 | 字节 | x-error-code | x-module-id | 归一化 sha |
|---|---|---|---|---|---|---|
| ① | `ZZZ115244NotAMethod`（随机） | 400 | 128 | `function.not.available` | 空 | `2c0ec63220767486` |
| ② | `MCS2_ModifyContractDividend`（真实 wire，模块 true） | 400 | 128 | `function.not.available` | 空 | `2c0ec63220767486` |
| ③ | `MCSFE_getDepositPaymentChannels`（真实方法，生产在用） | 401 | 87 | `login.not.session` | **空** | — |
| ④ | `MCSFE_collectFromDownline`（`CASHOUT3=false`） | 401 | 87 | `login.not.session` | 空 | — |
| ⑤ | `ODSFE2_PayoutDividend`（`DIVDISBURSE3=true`） | 401 | 87 | `login.not.session` | `DIVDISBURSE3` | — |
| ⑥ | `MCSFE_transferQuotaCount`（`DOWNQUOTMAN3=true`） | 401 | 87 | `login.not.session` | `DOWNQUOTMAN3` | — |

## 三条可确证结论（observed）

1. **`#543` 不可能是「模块关闭」的唯一解释。** ② 的候选模块 `DIVDISBURSE3`/`SIGNCONDIV3` 在两个真实租户的 `whitelabelVal` 里**都是 `true`**，却回 `#543` 且与随机名**逐字节同构** ⇒ 这个 `#543` 只能来自「名字在该前缀未注册」，不可能来自模块 `false`。
2. **`x-module-id` 为空 ≠ 未注册。** ③ 是生产在用的真实方法（充值渠道配置读面），零凭据下同样回空 xmid。⇒「xmid 空 ⇒ 未注册」这条反推不成立。
3. **模块 `false` 不构成零凭据请求的前置闸。** ④（`CASHOUT3=false`）照样到 `#385`（会话闸）而非 `#543`。

## 仍未判定（必须如实声明）

`#385` 是会话闸、位于模块判定**之前**。因此零凭据探测**只能证明「模块闸不先于会话闸」，不能证明「会话通过后模块 false 不会拦」**。corpus 里 `#543 + 非空 xmid = 模块关` 这一读法是**会话态实测**得出的，零凭据控制组既不证真也不证伪。两种读法并存，单发 `#543` 无判定力。

## 正确判据流程（三发 anchor 法）

```bash
B=https://www.88tvb.win
H=(-H 'Merchant: 88tvbhkdf1' -H 'Device: web' -H 'Language: CN' -H 'Content-Type: application/json')

# ① 目标方法
curl -4 -sk --noproxy '*' --path-as-is "${H[@]}" -X POST --data '{}' \
  -D - -o /dev/null "$B/wps/relay/<TARGET_METHOD>" | grep -iE '^(HTTP|x-error-code|x-module-id)'

# ② anchor：同轮同头，已知真实且在册的方法（期望 401 #385）
curl -4 -sk --noproxy '*' --path-as-is "${H[@]}" -X POST --data '{}' \
  -D - -o /dev/null "$B/wps/relay/MCSFE_getDepositPaymentChannels" | grep -iE '^(HTTP|x-error-code)'

# ③ 反 anchor：随机方法名（期望 400 #543）
curl -4 -sk --noproxy '*' --path-as-is "${H[@]}" -X POST --data '{}' \
  -D - -o /dev/null "$B/wps/relay/ZZZNotAMethod115244" | grep -iE '^(HTTP|x-error-code)'
```

判读：
- 目标 = ③ 且 ≠ ② ⇒ **只能**说「该名字在本前缀未注册」；**不能说**「模块关闭」，也**不能说**「该模块不可 dispatch」。
- 目标 = ② ⇒ 在册需会话，闸在会话层；`xmid` 非空仅表示声明了模块归属，**≠ 模块开启**。
- ② 也回 `#543` ⇒ 该 Merchant 头或该前缀整体不可达，本次全部 `#543` 作废，先换已知真实租户码。

**要定「模块 false 是否真拦」，唯一干净实验**：取一条模块 `false` 的**真实** wire，用自有会话各投 1 发。回 `#543` ⇒ 模块闸在会话后生效；回业务码 ⇒ 模块闸不存在。最佳样本：`MCSFE_collectFromDownline`（`CASHOUT3=false`）与 `MCSFE_convertPoint`（`PTSYS3=false`），两者均已证在册（`#385`/`#652`）。

## 影响（负面情报，省投入）

- 凡以「零凭据单发 #543 ⇒ 该面封盘」成立的封盘结论，都需要重新核对是否做过 anchor 对照。
- 在「找哪个租户把 `CASHOUT3`/`CREDITMAR3`/`PTSYS3` 打开」这条轴上不会产出：两真实租户 66 个资金语义键零差异、8 条资金 handler 归一化响应 sha 逐字节同构（这组结论是同条件跨租户对比，不依赖单发 #543 语义，仍然牢固）。
- `/wps/relay/` 下真实存在「模块 true 但方法未注册」的组合（②），所以「模块 true ⇒ handler 可 dispatch」这条反推也不成立。