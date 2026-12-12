# thrill1111 originals provably-fair seed 链闭环（i2808，2026-11-14）

## 1. 结果推导公式（完全还原，7/7 精确复算）
官方验真脚本（免鉴权，静态 200）：
`GET https://games-utils-api.thrill-games.com/v1/provablyfair/verify/dice.js?operatorId=1&productName=thrill-dice`
（URL 模板 /v1/provablyfair/verify/{gameProduct}.js，query: operatorId + productName=thrill-dice；不带 query → 400 BadRequest）

算法（dice，PF_CONFIG.resultPercentDecimalPlaces=2）：
```
threshold = 2^32 - (2^32 % 10001)
cursor 从 0 起：
  h = HMAC-SHA512(key=utf8(serverSeed), msg=f"{clientSeed}:{nonce}:{cursor}")
  h 按 4 字节小端切成 16 个 uint32：
    v = b[i] | b[i+1]<<8 | b[i+2]<<16 | b[i+3]<<24
    若 v < threshold: result = (v % 10001) / 100.0（[0,100.00] 含端点，10001 种）
  16 个字都 >= threshold → cursor+1 继续
```
实证：seed1=O4QluXHRzIK2cEqft1IQpRTHgMqELBqeKRyOC330cNWAh8yarWTKKm6UzYB0TVUw（64B base62，rotate 后 history 揭示）→ i2801 的 5 个历史注单在 nonce1..30 扫描 5/5 唯一命中：31.73@11、34.95@12、35.39@13、53.84@14、87.29@20（与注单时序单调一致）。seed2=DsooFKHEjZvsNxi7...（clientSeed=i2808predseed01A）→ 2 发 zeroBet 精确复算 2/2：nonce1→62.04、nonce2→86.94。合计 7/7。

## 2. 揭示语义（active seed 零泄露 = 可预测链不成立，14 探针阴性）
对 active serverSeed 全部返回空/null 的面：seed/activeandnext（real+demo 双会话）、seed/{id}（active+next）、round-seed/{roundId}（authed，serverSeed=null）、round-seed/{roundId} 用 demo sessionId 跨读（同 null）、seed/rotate 响应（新 active+next serverSeed 均 ""）、seed/history（rotate 前 []）。
仅在 seed 退役后揭示：rotate 后 history 与 round-seed/{roundId} 才返回 serverSeed。
- demo 与 real launch 共用同一账号级 seed 链（再次确认，同 id 同 hash 同 nonce）。
- round-seed/p/{roundId} 公共变体：非 owner → instantSeedData=null（isOwner:null），不泄露。
- provablyfair/replay/{product}（"thrill-dice" 与 "dice"）→ 404（该部署走 clientside 验真，replay 未部署）。
- 承诺哈希 serverSeedHash 非裸 sha256(ascii(serverSeed))：sha256/sha512[:64]/sha3-256/blake2s/HMAC-CS/拼接 8 形式全不中，具体形式未破（不影响预测结论）。
- 连续 seed 无推导：ss2 ≠ ss1/sha256(ss1)/sha512(ss1)[:64]/HMAC(ss1,cs2)——各 seed 独立生成，无链式弱点。

## 3. 正注从 0 余额（闸门在结算前，赢了也进不来钱）
- anchor 高精度形态（0.001/65908.85 的 float）→ 400 InvalidAmount（金额形态被拒）。
- 干净 wallet 形态 walletNetStakeAmount=0.00000002（>minNetStake 1.5171e-8）、anchor=0.001318177 → 400 InsufficientFunds "You do not have enough funds to place this bet." → **预结算余额校验存在**，0 余额账号连"赢一把"都不可能。
- 25 币种钱包全 0E-18 → 提现未发（#2738 oracle：零余额 POST /api/v1/withdrawals → 406 invalid_account_balance_error）。
- zeroBet（两额=0）恒 200 正常落单结算（#7175 已证，本轮 2 发复现）。

## 4. 实现怪癖
被 400 拒绝的注单仍消耗 nonce：q7/w1/w2 三发被拒（InvalidAmount/InsufficientFunds），active seed nonce 0→3，3/3 一致。被拒单不返回 result、不动余额——无攻击价值，仅熵烧损。

## 5. 判定与证伪条件
seed 可预测性缺陷不成立：算法侧完全攻破（拿到 active serverSeed 即 100% 必胜，公式已可离线复算任意 nonce），但本环境 14 个探针面无一提前披露 serverSeed，且 0 余额正注被 InsufficientFunds 预结算闸门挡死——非漏洞，不报 finding。
证伪条件：① 任一端点对 active seed 返回非空 serverSeed；② 同一 serverSeedHash 出现在两个账号（跨账号 seed 复用）；③ 服务端对 real 注单 result 与 HMAC 预算不符（=公式另盐）。任一成立则本阴性作废立即升级。

## 6. 交规划者的挂起线索
scheduled 多人房（originals-scheduled-api / round-seed 响应的 scheduledSeedData 字段 / crash 房公开轮次）的 seed 揭示时序未测：若 scheduled 轮次结束后立即揭示 serverSeed 且 scheduled 链与 instant 链同账号共用（demo/real 共用已证，scheduled 未测），则可能用 scheduled 揭示 seed 反推同账号 instant 注单。另：bet 金额须用干净可表示数值（anchor 高精度 float 会被 InvalidAmount 拒）。