# qzino.ai socket.io tasks 任务系统 —— 客户端自报状态即可完成并领取

## 0. 一句话
tasks 模块把「任务是否完成」完全交给客户端 socket.io 上报；服务端只校验 RPC 参数格式，
不校验真实浏览器推送订阅 / 社交账号授权，因此任意登录用户可 check→claim 白拿奖励。

## 1. 前置条件
- 任一有效玩家 JWT（可用钱包签名链自助建号：`auth.nonce` → `auth.sign` → 返回 JWT；
  见 kb 条目 `qzino-ai-socketio-wallet-signup-no-recaptcha-account-mint`）
- 请求头：`Origin: https://qzino.ai`、`Referer: https://qzino.ai/en/`、浏览器 UA
- 出口 IP 不在站点 is_restrict 区域；本机有系统代理时 `requests(trust_env=False)` / `curl --noproxy '*'`
- 注册被封时可用 `X-Forwarded-For: <其它未封 IP>` 绕过
- 依赖：`pip install requests eth_account`

## 2. Entry point
`https://qzino.ai/socket.io/`（Engine.IO v4 / EIO=4 polling，默认命名空间，事件名带点号，无 /namespace 前缀）

## 3. 复现序列（EIO=4 polling 手写客户端）

```text
# ① 握手：GET 取 sid
GET /socket.io/?EIO=4&transport=polling
-> 0{"sid":"<sid>",...}

# ② 接入默认命名空间
POST /socket.io/?EIO=4&transport=polling&sid=<sid>
body: 40
-> 40{"sid":"<sid>"}

# ③ 登录（拿可用会话）
POST ... body: 42["profile.token",{"token":"<JWT>","currency":"USDT","fingerprint":"<fp>","tz":-480}]
-> {"response":{"user":{"_id":"<uid>","currencies":{"usd":{"balance":0}},
                       "userTasksCount":7,"canWithdraw":true}}}

# ④ 列任务，定位目标（rewardType=points / 750 Points）
POST ... body: 42["tasks.getTasks",{}]
-> 7 条任务，含 {"_id":"69e80103d2735cada6d36ae2",
                 "name":"browserNotifications","rewardType":"points"}

# ⑤ 关键：不接真实推送端点，直接自报已订阅
POST ... body: 42["tasks.subscribeWebPush",{}]
-> [{"data":{"success":true,"subscribed":true}}]

# ⑥ 检查即通过
POST ... body: 42["tasks.check",{"taskId":"69e80103d2735cada6d36ae2"}]
-> [{"data":{"success":true,"result":true}}]

# ⑦ 领取
POST ... body: 42["tasks.claim",{"taskId":"69e80103d2735cada6d36ae2"}]
-> [{"data":{"success":true}}]

# ⑧ 回读：任务计数递减，余额不变（奖励是积分）
POST ... body: 42["profile.token",...]
-> "userTasksCount":6, "currencies":{"usd":{"balance":0}}
```

## 4. 副证：社交连接标志同属客户端可写、taskId 不校验
```text
42["tasks.markInstagramConnected",{"taskId":"deadbeefdeadbeefdeadbeef"}]
-> [{"data":{"success":true}}]

42["tasks.getUserConnectionInfo",{}]
-> {"instagramConnected":true,
    "instagramHardcodeTaskChecked":true,
    "connectedTelegram":false,
    "connectedX":false}
```

## 5. 阴性对照（说明不是全线失守，选点时别误判）
| 操作 | 返回 |
|---|---|
| 未 subscribeWebPush 直接 claim browserNotifications | `13064 "Enable browser notifications and try again"` |
| 未连接时 check telegram | `13060` |
| 未连接时 check discord | `13061` |
| 未连接时 check X | `13042` |
| 无 socialNetwork=instagram 的活跃任务 | 无法用伪造标志换现金奖励 |

## 6. 判据与价值边界
- 成立判据：`check → result:true` 且 `claim → success`，且 `userTasksCount` 递减；整个过程无任何真实
  外部订阅 / OAuth 回调。
- **必须回读 balance / 额度再定性**。本例 rewardType=points（750 积分），余额仍 0，
  `canWithdraw=true` 不代表可变现 → 记作「业务逻辑缺陷、仅白拿积分、未到资金面」。
  同类站点若任务奖励直接是现金/可提现额度，则升级为可直接变现。
- 这类问题的通用搜索面：socket.io / WebSocket RPC 里所有 `mark*` / `subscribe*` / `verify*`
  / `connect*` 事件，逐一发最小空 body 观察服务端是否无条件置位状态。

## 7. 失败常见原因
1. sid 只 GET 未 POST `40` 握手 → 发 42 无回包。
2. 缺 Origin/Referer 或非浏览器 UA → 握手被边缘拒。
3. 出口 IP 落在封禁区 → 登录/建号失败，先换出口或加 XFF。
4. `profile.token` 的 fingerprint 与 tz 缺失 → 会话不完整，tasks 事件返回未认证。
5. 直接把 points 奖励写成"出金成功" → 定性错误，回读 balance 是关键判据。
