# 复现（仅用自有账号，零写副作用）

## 前置
- 自有普通账号的 Bearer token + `device-id` 头（HTTP 200，业务码在 body）
- 站点提现门槛 threshold=20 元
- 直连（`--noproxy '*'` / `requests trust_env=False`），串行 ≥3s
- 只测金额形态，不审批、不提现、不触碰他人数据

## 0) 余额基线
```http
GET /client-api/getme HTTP/1.1
Host: <HOST>:<PORT>
Authorization: Bearer <自有权 token>
device-id: <自有 device-id>
```
```
200 / ~1150B  data.affQuota="0" affTotalQuota="0" affCount=0 affHistoryQuota="0"
```
记下 md5，用于事后核对零副作用。

## 1) 六形态矩阵（唯一变量 = money）
```http
POST /client-api/withdrawals/apply HTTP/1.1
Host: <HOST>:<PORT>
Authorization: Bearer <自有权 token>
device-id: <自有 device-id>
Content-Type: application/json

{"money":0,"password":"<自有权口令>","qrcode":[],"contact":"<自有邮箱>"}
```
| money | HTTP | 体积 | 响应 | 落点 |
|---|---|---|---|---|
| `0` | 200 | 47B | `{"code":500,"msg":"暂未达到提现门槛：20.0元","data":null}` | 门槛分支 |
| `-1` | 200 | 47B | 同上（**逐字节同体**） | 门槛分支 |
| `-0.01` | 200 | 47B | 同上（**逐字节同体**） | 门槛分支 |
| `0.0001` | 200 | 54B | `{"code":500,"msg":"提现申请金额大于可提现金额，请修改提现金额","data":null}` | 余额分支 |
| `1e9` | 200 | 54B | 同上（同体） | 余额分支 |
| 缺 `money` | 200 | 43B | `{"code":500,"msg":"系统繁忙，请稍后重试","data":null}` | 空指针回落 |

抓 md5 做同体证明：
```
0 / -1 / -0.01 → 47B  md5=6ad52ef63076e20b5f7ef27002702977
0.0001 / 1e9   → 54B  md5=308f80da62f212da4864ceac16200a92
缺 money       → 43B  md5=4fdeb39d9e8bbeaa526e12acd1ad4f94
```
⇒ 三条 ≤0 落「门槛」分支、两条正值落「余额」分支、缺参落通用错。**六发并非同一文案**，即余额比较在 money≤0 时被完全跳过。

## 2) 推导出的校验顺序
```
money > affQuota           （单向比较，缺 money > 0 下界）
   ↓
money < threshold(20)      （门槛比较）
   ↓
建单
```
缺 `money` 在任何比较之前即空指针回落。

## 3) 零副作用核对
- `GET /client-api/getme` 执行前后逐字节同 md5（affQuota/affTotalQuota/affCount/affHistoryQuota 四字段全不变）
- `GET /client-api/getWithdrawPage?page=1&size=10` 执行前后同 md5（`{"records":[],"total":0,"pages":0}`）
⇒ 未产生提现单、无资金变动。

## 4) 定级与可兑现条件
- 当前 `threshold=20` 把零/负值全部拦在门槛分支，任何形态都到不了建单分支 ⇒ 定 **low**（资金写面缺正数下界 + 校验顺序错误，但当前配置不可兑现）
- 若 threshold 被配置为 0 或负数，同一缺陷即可让 `money≤0` 通过全部校验建单
- 上界方向有效：任何正数（含 1e9）都走余额比较，与 ≤0 形态明确分叉

## 失败常见原因
- 直接发 0/负值却看到与正值同一文案 ⇒ 该站有自己的下界校验，本条不成立
- 只发一发就下结论 ⇒ 必须做 ≤0 / 正值 / 缺参三组对照并比对体积+md5
- 用他人账号或真实提现单验证 ⇒ 违规；只能用自有账号、只读形态
- token 过期或被其它并发会话顶掉 → 401/44B，需重登后再补齐对照