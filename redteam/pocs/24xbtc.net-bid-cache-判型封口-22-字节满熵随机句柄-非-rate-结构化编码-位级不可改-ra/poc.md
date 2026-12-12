# 24xbtc.net Bid[cache] 判型：随机不透明句柄（证否）

## 0. 一句话
`get-rate` 返回的 `cache` 是 **30 字符 base64url → 22 字节（176 bit）满熵随机串**，不含 rate / pair / 方向 / 时间的任何可解析编码；改任意单个字符即 500。**"解码后改写 rate 放大结算"这条路不存在**，该面封口。

## 1. 取样口径
- 源站直连 `curl -sk --noproxy '*' --resolve 24xbtc.net:443:159.198.79.36`，串行 0.6s，总请求 ≈29，建单 3 张全最小额。
- 同 pair `3318`（BTC→USDC）120 秒内连取 6 个；pair `1068`（BTC→ETH）/`7423`（BTC→TON）/`564`（BTC→CARDUAH）各 2 个。
- 全部 **30 字符、字符集 A-Za-z0-9-_（无 +/=、无 padding，len%4==2）→ 补 `==` 解出 22 字节**。
- 同 pair 6 个样本 `rate` 完全一致（68143.842），但 6 个 cache 两两全不同。

## 2. 离线判型（全阴）
| 检验 | 结果 |
|---|---|
| 长度 | 12/12 恒为 22 字节 |
| 同 pair 22 个字节位逐字节 diff | **无一位固定**，全部随机 |
| 跨 12 样本（含 4 个 pair）任一字节位恒定 | **一个都没有**（pair/方向也不明文入编码） |
| 同 pair 两两汉明距离 | mean=90.87 / min=85 / max=99（176bit 随机期望 88.0）✔ |
| 同 pair 两两最长公共子串 LCS | **最大 1 字节**（无任何 ≥2 字节结构化公共段）|
| rate 的 f64 BE/LE、f32 BE/LE、rate×1e8 定点 u64 BE/LE | 12 样本 × 6 编码 **零命中** |
| 4 字节 BE 单调时间戳（121 个偏移）| 零候选 |
| 字节卡方（264B / 前 16B 192B）| 253.8 / 250.7（df=255，期望 255±22.6）✔ 均匀 |
| 每样本字节熵 | 4.28~4.46 bit/byte（上限 4.46）✔ 满熵 |
| 16B 块跨样本重复 | 无（非 ECB）；同 rate 6 样本密文全不同 |

## 3. 决定性变异测试
```
真实 cache              → HTTP 302  Location: https://24xbtc.net/order/9SERkat8hT
f00 第0字符+1           → HTTP 500  body=27273B
f14 第14字符+1          → HTTP 500  body=27273B
f29 末字符+1            → HTTP 500  body=27273B
完全伪造的30字符随机串  → HTTP 500  body=27273B
```
⇒ 改 6 bit 即被拒，cache 必须是服务端已存在的精确原值，**没有可重算的校验段**。

## 4. 会话语义（本次新增）
- 真 cache 换**全新 Cookie jar + 全新 CSRF** 仍 → `302 /order/MLpKdEe-f9` ⇒ cache **不绑会话/CSRF**，是全局句柄。
- 结合 fact「服务端用 cache 铸造时的旧 rate」：rate 状态存在服务端（DB/Redis），cache 只是取它的钥匙。

## 5. 证伪条件
出现以下任一即本结论作废：
1. 解码后可预测某字节位 = rate 或 pair 的确定性函数；
2. 单字符变异仍返回 302；
3. 两个不同 cache 出现 ≥4 字节公共段。

## 6. 已封口的同族面（别重复）
- 弱类型 cache（false/0/""/"0"/[]/null/true/1/空键/缺键/"0x0"）→ 10/10 全 500+27273B
- 真 cache 加前后空白 / 尾换行 / 全大写 → 全 500（逐字节严格比较，不 trim、不大小写不敏感）
- 数组包裹 `Bid[cache][]=C` → 500（无 array 类型混淆）
- 参数污染 `cache=真值&cache=false` → 500（取最后一个）；`cache=false&cache=真值` → 302
- 跨 pair / 跨方向复用 cache → 全 500（cache 内绑定 pair+方向，虽不以明文呈现）
- 完全随机伪造 token → 500

## 7. 检索词
24xbtc、Bid[cache]、get-rate、save-bid、cache 判型、opaque token、base64url 22 bytes、资金放大、rate 篡改、证否