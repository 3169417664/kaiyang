# siteCode=3723 gameCenter 族第 5 组门挂载不一致：gold / recentPlatformList / logoutGame 未挂 41020 平台门

## 静态契约（i803/chunk-closure-startup.D7oxKvgt.js 逐字）
```
CP = () => Y.request({url:`/api/gameCenter/gold`,method:`post`},{oss:{enable:!1}}).then(e=>e.data.data)   // 无 data
// 消费点（仅写前端本地 store，无服务端置入）：
g = async () => { let [e,t] = await EE(CP()); !e && t && X().updateUserInfos({
    auditMode:t.auditMode, bonus:t.bonus, game_gold:t.game_gold,
    totalGold:t.totalGold, bonusRequireBet:t.bonusRequireBet }) }

mU = async () => (await z.request({method:`post`, url:`/api/gameCenter/gameApi/recentPlatformList`})).data.data  // 无 data
gU = async e => (await z.request({method:`post`, url:`/api/gameCenter/gameApi/RefreshGold`,
    data:{os_type:3, platformIdList:e}})).data.data
apiGameLogout(e, t='') -> url:`/api/gameCenter/gameApi/logoutGame`, method:'POST',
    data:{...e, os_type:RV(), callContext:JSON.stringify(BV(t))}, crypto:{enable:!1}
// 调用点：apiGameLogout({token:e.token}, 'multi terminal login')
```

## 实测（7 发，A 态严格无 token 优先，间隔≥0.9s）
| tag | path | tok | HTTP | len | 回显 |
|---|---|---|---|---|---|
| S1 | /hall/api/member/getFastLogin | static | 200 | 2392 | code:1 session_key=b2e3d672 username=236986649 game_gold=2000 |
| C1 | /hall/api/gameCenter/gold | **NONE** | 200 | 216 | **code:1** game_gold=2000 totalGold=2000 auditMode=1 |
| C1b | 同上 | static | 200 | 216 | 逐字同形（A≡C） |
| P1 | /hall/api/gameCenter/gameApi/recentPlatformList | **NONE** | 200 | 88 | **code:1** data:[] |
| X1 | .../gameApi/zzz_notexist | NONE | 404 | 9 | Not Found（阴性对照） |
| L1 | .../gameApi/login {gameid:0,os_type:3} | NONE | 200 | 94 | 41020「操作失败」（族门正常） |
| L2 | .../gameApi/logoutGame {os_type:3,token:''} | NONE | 200 | 128 | **code:1** {game_gold:2000,code:0} |

## 判读
1. gold **不是**模板资金置入面，而是免门余额读面（服务端按设备态 guest 上下文算出的 2000 模板值，与 getFastLogin 会话 game_gold 同源）。意图设想的「gold 置入→进游戏→RefreshGold 拉回」三步闭环**在 guest 态结构性不可达**，直接根因是 recentPlatformList 回空平台清单（无平台可进、无 platformIdList 可填），而非「平台侧余额为零」。
2. 41020 平台门在 gameCenter 族是**端点级按路由挂载**：同族 login / getPlatformBalance 仍 41020，而 gold / recentPlatformList / logoutGame 三端点免门。与 RefreshGold(#24178)、resetPwd(#17520)、certify vwpV2/payBindCardV2(#23147/#24233)、yuebao getSetting(#27268) 同型，为本站第 5 组「族内门挂载不一致」样本。
3. **logoutGame 是未验证的高价值候选**：免门且 body 接受 token 字段用于定位游戏会话（前端以 'multi terminal login' 场景调用）。空 token 提交即 code:1；若服务端不校验 token 归属 → 任意匿名者强制登出他人游戏会话（会话管理缺陷/定向 DoS）。跨会话生效性未验证。

## 复现要点
- HOST 必须是同后端网关 `www0116svipsnakak.wasfs.vip`，不是主站前端 :7988 边缘（那里 POST 会被 OSS 层 405/404）。
- chipher 信道：AES-128-CBC，K1 = md5(token + md5(token)).slice(2,18)，token 用公开静态游客 token `b2e3d672-9d88-47a7-81b4-9d7ffc62054f` 派生 = `46233ef7d5e864a0`，IV=`5421698523412578`，`content-type: text/plain` + `x-data-mode: chipher`。
- A 态严格**不写 token 头**（写随机假值会撞 410099）。