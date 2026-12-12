# /hall/api/active/* 领取/写面：认证前置门缺失 + 会员档离开试玩门 + 内部 Go 结构体名/字段级校验语义泄露

## 一句话
active-server-v2 的 15 条领取/写 action 在 handler 前**无会话/认证门**：guest 与正式会员都直达业务层。会员档下 8 条**离开** 41040「试玩账号不能领取」试玩门，进而回吐 `OpenBlindBoxReq.OpenCount must between 1~50`、`领取id不能为空` 等**内部 Go 结构体名 + 字段名 + 取值范围**，`useDiscountCode` 空体即 code:1 回吐 12 字段完整失败态结构。全程零资金、零状态变更（写后 accountTotal 16 项仍全 0）。

## 前置条件
1. 目标为同族站群 `/hall/api/*` 真网关（响应带 `X-Env-Go-Biz-Active-Server-V2: 0`），**不是主站前端域**（主站 /hall/api/* → SPA 404/310B 假阴性）。
2. 一条**正式会员会话**（accountType=2；guest/试玩账号会停在 41040「试玩账号不能领取」）。
3. 密文通道：请求体 `AES-128-CBC / ZeroPadding`，`k2 = md5(session_key + uid)[:16]`，`IV = "5421698523412578"`，裸 base64；头 `x-data-mode: chipher`、`token: <session_key>`、`siteCode: <siteCode>`；Content-Type `text/plain`。
4. **必须直连**：python `requests(trust_env=False)` 或 `curl --noproxy '*'`（该站族对平台代理 TLS EOF，走代理=全阴性假结论）。

## 复现步骤

### 0) 加密辅助（python）
```python
import hashlib, base64, json
from Crypto.Cipher import AES
IV = b"5421698523412578"
def k2(session_key, uid):
    return hashlib.md5((session_key + str(uid)).encode()).hexdigest()[:16].encode()
def enc(obj, key):
    data = json.dumps(obj, separators=(",", ":")).encode()
    pad = 16 - len(data) % 16
    return base64.b64encode(AES.new(key, AES.MODE_CBC, IV).encrypt(data + b"\x00"*pad)).decode()
```

### 1) 会话与资金基线（先做，否则无法证明「零增量」）
```bash
# 会话为正式会员（非 guest）
POST /hall/api/member/v2/user/info   body=enc({"action":[0]})
# → 200/320B {"code":1,"data":{"basic":{"username":"<UA>","accountType":2}}}

# 写前资金基线
POST /hall/api/finance/user/accountTotal   body=enc({})
# → 200/576B code:1，16 项全 "0"（balance/total_active_amount/total_returngold_amount…）
```

### 2) 核心结构体级泄露（本轮最强档）
```bash
POST /hall/api/active/blindBox/openBlindBox   body=enc({})
# → 200/120B
# {"errorCode":41040,"code":0,"msg":"VerifyCheckReq OpenBlindBoxReq.OpenCount must between 1~50 now=0","time":...}
# 响应头：X-Env-Go-Biz-Active-Server-V2: 0
```
⇒ 空体直达 handler 内参数校验、回吐 Go 结构体名 + 字段名 + 范围；前端 chunk 中该调用为 `POST data:{blindBoxType, openCount, openType}`。

### 3) 具名字段级 required 门（svip）
```bash
POST /hall/api/active/svip/receiveSvip   body=enc({})
# → 200/64B {"errorCode":41040,"msg":"领取id不能为空"} + X-Env-Go-Biz-Active-Server-V2: 0
```

### 4) 唯一空体 code:1 叶（无身份门、无 required 门）
```bash
POST /hall/api/active/useDiscountCode   body=enc({})
# → 200/408B code:1 data.status=2「兑换码有误或已过期」
# 12 字段全 0：discountCode/codeType/activeId/amount/gameGold/withdrawLimit/
#              codeCountdown/maxAmount/codeLimitTime/riskFailTimes/riskRemainTimes/riskLockMinutes
```

### 5) 其余写面档位（空体）
```bash
POST /hall/api/active/returnGold/recv            # → 200/62B {"errorCode":41040,"msg":"该奖励已领取"}
POST /hall/api/active/chop_one_knife_new_turn   # → 200/76B 4104999001/999001「活动不存在或者已过期」
POST /hall/api/active/receiveDuplBonus|surprise/reward|receive   # → 62B「请求参数错误」
POST /hall/api/active/turntable/receive|tasks/receiveOne|request_reward|returnGold/ratiotable|receiveSignDulpBonus
                                                 # → 86B handler 内 trace-hash 错误
```

### 6) guest 对照（证明「会员档位移」而非身份无关）
guest 会话（C 态）空体打上述同 8 条 → 一律 **200/80B 41040「试玩账号不能领取」逐字节同形**。
⇒ 两重结论：① guest 也能进 handler ⇒ **handler 前无会话/认证门**；② 会员档 8/8 离开试玩门 ⇒ 门是业务层身份判断，非网关统一拦截。

### 7) 负控（排除「404 是拦截」的误读）
```bash
POST /hall/api/active/receivereward   # 与 receiveall、coupon/use
POST 与 GET 均 → 404/9B "Not Found"，无任何 X-Env 头
```
⇒ 结构性未挂载（未注册），证明上述 404 是路由不存在而非安全拦截。

### 8) 零资金 / 零状态变更闭合
```bash
POST /hall/api/finance/user/accountTotal   body=enc({})   # 写后回读
# → 200/576B，16 项仍全 "0"，与写前逐字节同形
```

## 判据速记
| 观察 | 含义 |
|---|---|
| 空体 → 200 + `X-Env-Go-Biz-Active-Server-V2` + 具体结构体/字段名 | 认证前置门缺失 + DTO 泄露（核心） |
| guest 空体 → 80B 41040 试玩门；会员空体 → 64/120/408B 字段级 | 会员档离开试玩门（门位位移） |
| 404/9B 无 X-Env | 该 action 未挂载（负控，不是拦截） |
| 补真值后 accountTotal 出现非零增量 | 升级为上分链路 → 立即停手并按 critical 重开 |

## 影响与边界（严格不放大）
- 坐实：认证前置门缺失（guest 与会员均可直达业务微服务 handler，仅靠业务层身份码/参数码拦截）+ 内部 Go 结构体名/字段名/范围与失败态结构泄露（可直接指导后续 DTO 构造）。
- **不构成**上分/发钱链路：无奖励入账、无余额或状态增量，全程只读语义的写接口探针。
- 定级 low。

## 失败时常见原因
1. 打了主站前端域 → SPA 404/310B；必须打同后端 api_domain。
2. 用 guest/试玩会话 → 全部 80B 41040，看不到 DTO 文案；必须正式会员 accountType=2。
3. k2 派生错/IV 错/未 ZeroPadding → 解密失败或「参数异常」。
4. 走了 mitm 代理 → TLS EOF / 000，全阴性假结论。
5. `token` 头填随机假值 → 网关 410099 拦截（该族部分站点要求整字段删除）。

## 证伪条件
① 若任一条复打出现 accountTotal 非零增量或 status 翻转 → 按上分链路 critical 重开；
② 若 blindBox 补真值后开出真实奖励 → 该叶翻为可推进；
③ 若 guest 档对 blindBox/useDiscountCode 回同样 120B/408B → 「会员档位移」表述修正为与身份无关。