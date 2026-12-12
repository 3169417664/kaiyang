# /hall/api/finance/pay/calculateGift：calMode 键有无切换「活动赠金」分支

## 0. 结论与边界（先读）

同一账号、同一金额、同一渠道下，`POST /hall/api/finance/pay/calculateGift` 的分支**完全由客户端 body 里有没有 `calMode` 键决定**：

- 带 `"calMode":2`：HTTP 200 / **3373B**，`data.activeRes = {}`，只回 `recommendMoneyGift` 8 档（300/39、500/43、1000/127、2000/147、5000/477、10000/1077、30000/2577、50000/4777）。
- **仅删掉 `calMode` 这一个键**（其余逐字节相同）：HTTP 200 / **6229B**，`data.activeRes` 下发真实活动赠金明细：
  - `active_list`：`active_id 882`（First Deposit Extra Reward，9 条规则）+ `871`（New member benefits，6 条规则）+ `879`（Daily recharge rebate，12 条规则）；
  - 规则里带 `can_give_reward: true`、`give_reward_amount`（882→30、871→6、879→3）；
  - `total_give_reward: 39`（PKR）；
  - `rechargeOrderGiveRewardDetailStr` = `{"rewardList":[{"aId":882,"r":30},{"aId":871,"r":6},{"aId":879,"r":3}]}`；
  - `payCurrencyActiveGiftAmount` / `memberCurrencyActiveGiftAmount` 由 `"0"` → `"39"`。
- **服务端真实计算，不是回显**：882/871/879 三个 activeId 及 871/879 的规则均不在客户端提交的 `calculateGiftConfigJson`（PPL_1380188）里；39 = 30+6+3 由三个不同活动加总，单一配置无法伪造出该结果。
- **重复性**：把 `queryActiveRewardStr.clickActiveActiveId` 从 882 换成 2930，省略 calMode 仍返回逐字相同的 6229B / 三个活动，说明 `clickActiveActiveId` 不参与筛选，**calMode 键的有无才是唯一切换量**。
- **影响边界（严格）**：本轮只做计算，**没有领取动作、没有余额跃迁**（`/hall/api/finance/claim/userInfo` 仍 `totalDeposit=0 / totalWithdraw=0 / claimAmount=0`）。成立的是「活动赠金资格与金额可由一次客户端调用确定并下发真实活动/规则标识」，故定 **medium**；真正的领取写面 `/hall/api/active/recharge/financeGiveReward` 本轮未打，不主张可领取或可提现。

## 1. 前置条件

| 项 | 要求 |
|---|---|
| 会话 | 一枚自建**普通正式会员**（accountType=2）；`token` = session_key，同时需要 `uid` |
| 密钥 | `k2 = md5(session_key + uid)[:16]`（不是 md5(token) 单参） |
| 信封 | `x-data-mode: json_cipher`：AES-128-CBC / **PKCS7** / `IV=5421698523412578` / body `{"encryptString":"<base64(cipher)>"}` |
| 头族 | `siteCode: 2860`、`platformType: 6`、`currency: PKR`、`language: en`、`x-version: 7.6.53`、`domain: <主域>`、`x-device: 1-6`、`devicetype: PC_Windows`、`clienttimezone: Asia/Karachi` |
| 网关 | 只打**同后端 api_domain**（响应带 `x-env-go-biz-finance-center: 0`；活动分支额外带 `x-env-go-biz-active-server-v2: 0`），不要打主站前端域（回 SPA 404 假阴性） |
| 直连 | **必须** `curl -sk --noproxy '*' --http2`（该域对平台代理常 TLS 握手失败，是第一假阴性来源） |
| 配置串 | `calculateGiftConfigJson` 取 `GET /hall/api/finance/payplatformlistV3` 的 `data.list[]` 里目标 `payTypeId` 那条的 `calculateGiftConfig` **原对象串**（本例 payTypeId=1380188，`calculateChildList[0].id=2520574`，首档 amount=300） |

## 2. 复现步骤（单变量对照）

```python
# 依赖：python3 + pycryptodome；全程 curl -sk --noproxy '*' --http2 直连
import base64, hashlib, json
from Crypto.Cipher import AES

API   = 'https://js.pk177.win'      # 同后端 api_domain
SITE  = '2860'
TOKEN = '<session_key>'             # 登录后拿到的 token
UID   = '<uid>'
K2    = hashlib.md5((TOKEN + str(UID)).encode()).hexdigest()[:16].encode()
IV    = b'5421698523412578'

def enc(obj):
    data = json.dumps(obj, separators=(',', ':'), ensure_ascii=False).encode()
    pad  = 16 - len(data) % 16
    ct   = AES.new(K2, AES.MODE_CBC, IV).encrypt(data + bytes([pad]) * pad)
    return {'encryptString': base64.b64encode(ct).decode()}

HDRS = {
    'siteCode': SITE, 'platformType': '6', 'x-data-mode': 'json_cipher',
    'currency': 'PKR', 'language': 'en', 'x-version': '7.6.53',
    'domain': '<主域>', 'x-device': '1-6', 'devicetype': 'PC_Windows',
    'clienttimezone': 'Asia/Karachi', 'Content-Type': 'application/json',
    'token': TOKEN,
}

# 0) 先取 calculateGiftConfigJson（GET /hall/api/finance/payplatformlistV3）
#    取 data.list[] 中 payTypeId=1380188 的 calculateGiftConfig 原对象串
CFG = '<PPL_1380188.calculateGiftConfig 原对象串，约 2933B>'

base = {
    'payCurrency': 'PKR', 'memberCurrency': 'PKR', 'amount': 300,
    'channelId': 2520574, 'calculateGiftConfigJson': CFG,
    'payTypeId': 1380188, 'amountMode': 0, 'calActiveMode': 0,
    'queryActiveRewardStr': json.dumps({
        'clickActiveActiveId': 882, 'clickActiveRuleId': 0,
        'payTypeId': 1380188, 'clickActiveRuleNeedMinAmount': 300,
    }, separators=(',', ':')),
}

# D2 阳性对照：带 calMode:2
d = dict(base); d['calMode'] = 2
# POST $API/hall/api/finance/pay/calculateGift  头族见上  body=enc(d)
# 期望 200 / 3373B / data.activeRes={} / recommendMoneyGift 8 档

# E1 核心：仅删除 calMode 键，其余逐字节相同
e = dict(base)          # 不写 calMode
# POST 同 URL 同头  body=enc(e)
# 期望 200 / 6229B / data.activeRes.active_list 3 条 / total_give_reward=39

# E2 重复性：把 clickActiveActiveId 换成 2930，仍然省略 calMode
e2 = dict(e); e2['queryActiveRewardStr'] = e['queryActiveRewardStr'].replace('882', '2930')
# 期望仍 200 / 6229B，active_list 逐字相同 → 证明切换量是 calMode 而非 activeId
```

## 3. 判据

| 分支 | body 差异 | HTTP/长度 | 响应关键字段 |
|---|---|---|---|
| 推荐档 | `calMode: 2` | 200 / 3373B | `data.recommendMoneyGift` 8 档；`data.activeRes = {}`；`payCurrencyActiveGiftAmount = "0"` |
| 活动赠金 | **删掉 calMode** | 200 / **6229B** | `data.activeRes.active_list` 3 条（882/871/879）、`total_give_reward = 39`、`give_reward_amount`、`payCurrencyActiveGiftAmount = "39"`；响应头多 `x-env-go-biz-active-server-v2: 0` |

一句话判读：**同账号同金额同渠道，只改 `calMode` 键的有无，响应体 3373B→6229B 且 active_list 从 `{}` 变为 3 个真实活动 —— 即分支由客户端单字段决定。**

## 4. 前端代码坐实（非客户端造假）

`optimized-chunk-member-interaction.<hash>.js` 逐字：

```js
if((r==null?void 0:r.calMode)===un.CalculateAllBonusAmounts){
  ... d.value = A.data.data.recommendMoneyGift; ge(!0,'recommendations-applied'); return !0
}
if(e.value=A.data.data,(x=e.value)!=null&&(x=x.activeRes.active_list)!=null&&x.length){
  t.value = te(...activeRes.active_list)
}
```

且前端组装器本身**不传 `calMode`**（只被可选参数覆盖）→ 「省略 calMode」是主流程真实形状，「calMode:2」是只取推荐档并提前 return。同一段代码还证明消费面：`activeRes.rechargeOrderGiveRewardDetailStr` 直接进入「预计到账」明细、`activeRes.total_give_reward` 直接进入合计。

## 5. 影响边界（不夸大）

- **成立**：服务端对同一账号/金额/渠道按请求里的 `calMode` 走两个互斥分支；活动分支下发真实活动 ID、规则 ID、`can_give_reward`、`give_reward_amount` 与 `total_give_reward=39`。即「活动赠金资格与金额可由一次客户端调用确定」。
- **未成立**：本轮无任何领取动作、无余额跃迁（`/hall/api/finance/claim/userInfo` 200/341B 仍 `totalDeposit=totalWithdraw=claimAmount="0"`）；`giftRecvV2` / `receiveSvip` 也未打。故定 medium。
- **未验项**：`calculateGiftConfigJson` 由客户端明文提交并驱动 `recommendMoneyGift` 计算（档位篡改风险，inferred）；真正的活动赠金领取口是 `/hall/api/active/recharge/financeGiveReward`（本轮未打）。后续应验证「领取是否复用 calMode 分支的结果、是否二次校验资格」。

## 6. 常见失败原因（踩坑清单）

1. **走平台代理** → TLS 握手失败/空回，误判接口不存在。必须 `--noproxy '*'`。
2. **k2 算错** → 必须 `md5(session_key + uid)[:16]`；`session_key` 是 `token`，不是 `jwt_token`。
3. **信封用错** → 本叶是 `json_cipher`：AES-128-CBC/**PKCS7** + `{"encryptString": base64}`；与同族 `chipher`（ZeroPadding + 裸 base64）不通用。
4. **打错域** → 只打 api_domain；主站前端域回 SPA 404，且响应无 `x-env-go-biz-finance-center: 0` 即说明没到真叶。
5. **`calculateGiftConfigJson` 自造/截断** → 必须原对象串整段提交（约 2933B）；截断或重新序列化会改变计算分支/报解析错。
6. **只用 activeId 判断** → `clickActiveActiveId` 不参与筛选，换 882/2930 结果相同；唯一变量是 `calMode` 键。
7. **只打一发就下结论** → 必须做「带 calMode / 删 calMode」单变量对照，且最好各两发（不同 activeId）排除偶然。

## 7. 证伪条件

1. 删掉 `calMode` 后仍回 3373B 且 `activeRes={}` → 本条作废（实测反向：6229B + active_list 3 条）；
2. 带 `calMode:2` 与省略 `calMode` 的 `active_list` 相同 → 「calMode 决定分支」不成立（实测 D2 为 `{}`，反向）；
3. 响应中的 `can_give_reward` / `give_reward_amount` 只是回显我方提交的 `calculateGiftConfigJson` → 「服务端真实计算」结论需改写（实测 882/871/879 与 871/879 规则均不在提交配置内，39=30+6+3 跨三活动加总，排除回显）；
4. 若日后该 `active_list` 在任何请求下都不产生可领取写入或余额变化 → 影响应下调为 low。