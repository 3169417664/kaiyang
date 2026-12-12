# RGS statefulGames 多笔 bets 开局 → 永久卡死、扣款不退

## 结论

`POST /platforms/{platformCode}/games/statefulGames/start` 的请求体支持 `bets` 数组，服务端**完整接受多笔**：
逐笔建注单、逐笔扣款、各返回一个 `betId` 且 `status=PENDING`，整体 200。

但后续 `POST .../statefulGames/action` 在写库时断言注单数量必须为 1：

```
Unexpected number of bets associated with stateful game: <gameId>. Expected exactly 1 bet
```

于是 **2 笔及以上 = 该局永不结算**，已扣余额留在 PENDING 注单里不退。客户端/运营侧都无自愈路径。

## 前置

1. 任一开放自助注册的 RGS 平台（如 `peakplay`）自建玩家，取得 Bearer `sessionToken`。
2. `POINTS` 余额 ≥ 下注合计（每复现一次真实扣款，务必用小额、用自建号）。
3. 直连 `<RGS_API>`（`api.{env}.rgs.rubygames.tech`）；走平台前端代理会被改写，本机有全局代理时用 `requests(trust_env=False)` 或 `curl --noproxy '*'`。

## 复现

变量：`API=https://api.production.rgs.rubygames.tech/platforms/peakplay`，`TK=<self sessionToken>`，`G=paddys-cauldron-chaos`。

### 0) 基线（单 bet 必须能正常结算，证明通道与账号可用）

```bash
curl -s --noproxy '*' -X POST "$API/games/statefulGames/start" \
  -H "Authorization: Bearer $TK" -H 'Content-Type: application/json' \
  -d "{\"gameCode\":\"$G\",\"config\":\"easy\",\"bets\":[{\"betAmount\":10,\"currency\":\"POINTS\"}]}"
# 200，accounts[].balance 减少 10，bets 长度 1
```

随后对返回的 `gameId` 反复 action（`settle`）应能 200 结算。

### 1) 两笔 bet 开局（问题触发点）

```bash
curl -s --noproxy '*' -X POST "$API/games/statefulGames/start" \
  -H "Authorization: Bearer $TK" -H 'Content-Type: application/json' \
  -d "{\"gameCode\":\"$G\",\"config\":\"easy\",\"bets\":[{\"betAmount\":10,\"currency\":\"POINTS\"},{\"betAmount\":10,\"currency\":\"POINTS\"}]}"
```

实测回显（200）：

```json
{"gameState":{},"accounts":[{"balance":19366,"currency":"POINTS"}],
 "bets":[{"betId":"…be0","status":"PENDING"},{"betId":"…b78","status":"PENDING"}]}
```

余额 19386 → 19366，**已实际扣 20，产生两条 PENDING 注单**。

### 2) 任何 action 都失败（判据）

```bash
curl -s --noproxy '*' -X POST "$API/games/statefulGames/action" \
  -H "Authorization: Bearer $TK" -H 'Content-Type: application/json' \
  -d "{\"gameCode\":\"$G\",\"gameId\":\"<上一步 gameId>\",\"action\":[]}"
```

```json
400 {"error":{"message":"Failed to update stateful game: Failed to update game on database: Unexpected number of bets associated with stateful game: 01a1c03a-…-baae48baeb21. Expected exactly 1 bet"}}
```

`"action":[{"action":"settle"}]` 与 `{"action":{"action":"settle"}}` 均同一 400。

### 3) 立体变体（确认与金额无关、且只有 2 元素 action 数组能短暂推进）

- `bets=[{"betAmount":10000},{"betAmount":10}]` → 200，余额 19366 → 9356（一次扣 10010），同样卡死。
- 唯一能「推进」的形状是 action 数组**恰好 2 元素**：

```json
{"action":[{"action":"pick-pot","potIndex":0},{"action":"settle"}]}
```

前两次返回 200、`numRows` 递增到 4，之后回落到同一 400。
- `GET /games/statefulGames/info`（或对应 info 路由）的 `pendingGames` 中，两局长期保留 2 笔 `PENDING`、`numRows=4`，余额 9356 不回退。

## 判定

- 200 + 余额按合计扣减 + 多条 `PENDING` betId → 卡死已成立；
- 后续 action 恒 400 且 message 含 `Expected exactly 1 bet` → 坐实单 bet 硬编码；
- pendingGames 长期挂起且余额不动 → 资金面影响（medium：单次损失=下注合计，可累积）。

## 失败时的常见原因

| 现象 | 原因 |
|---|---|
| start 直接 4xx | `config`/`gameCode` 与该 stateful 游戏不匹配，或余额不足 |
| 请求被改成别的租户/签名 | 走了平台前端代理，需直连 RGS API |
| 403/连接异常 | 本机系统性代理（mitmproxy）接管，用 `trust_env=False` / `--noproxy '*'` |
| action 200 但很快又能 continue | 用的是 2 元素 action 数组的短暂窗口；再看 pendingGames，若仍 2 笔 PENDING 即已卡死 |
| 想靠 action 自救 | 无解，只能等服务端/运营修数据；不要在同一局反复 settle 消耗时间 |

## 关联

同一路由的跨玩家越权（action 不校验 gameId 归属）见 kb 条目 `rgs-statefulgames-action-gameid-idor-cross-player-settle`（id 1178）；本条是多笔 bets 的状态机缺陷，两者独立。
