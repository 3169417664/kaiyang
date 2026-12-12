# 2g93.cc 返水(rebate)族真实路由与调用契约还原

> 复用价值：① 一套「混淆 SvelteKit bundle 符号 → 真实 URL/入参」的还原流程；② 一个高发误判的纠正——**rebate 族回 400 通常是键集/方法错，不是路由未挂载**；③ 明确「领取返水」是零参数动作，金额由服务端算，客户端没有金额入参，不要把「金额篡改」浪费在这一族上。

## 0. 结论速览

| 前端符号 | 真实路由 | 方法 | 入参 | 说明 |
|---|---|---|---|---|
| aQ (`Ja`) | `/clientapi/LIVE-MEMBER/rebate/series` | GET + SM2 加密 query | `{type:"3"}`（期数/游戏类型档） | 返水档位列表，返回 lotteryId/lotteryName/backRate/betCount/nextBackRate/nextBetCount/estimatedAmount |
| aR (`Qr`) | `/clientapi/LIVE-MEMBER/rebate/cashing/prize/amount` | GET + SM2 加密 query | 无 | 可领取金额（本条未观测到回包） |
| aS (`Jr`) | `/clientapi/LIVE-MEMBER/rebate/cashing/prize/all` | GET + SM2 加密 query | **零参数（空对象）** | **前端「领取返水」按钮的唯一调用点**；返回 `data{bonusAmount,points,couponList}` |
| aT (`$r`) | `/clientapi/LIVE-MEMBER/rebate/config` | GET + SM2 加密 query | 无（或 gameType/lotteryId） | 返水配置（本条未观测到回包） |

四条全部走 GET 封装 `t0`（同 chunk 的 `ax` 是 POST 封装），**无一 POST**。

关键安全含义：领取动作 `aS(Jr)` 的调用点是 `Jr({})` 空对象，前端仅用 `je = se > 0`（可提额度 > 0）决定按钮是否可点，**请求里不存在 amount / bonusAmount / 任何金额字段**；金额完全由服务端按 `backRate × betCount` 计算后下发。因此「客户端改金额 / 改订单额」这一传统伪造入金轴在返水族**结构上不存在**，要打只能打服务端计算规则本身（本任务未证实）。

## 1. 前置条件

- 目标可达：`https://2g93.cc`（本目标必须**直连**；平台/本机代理出口会 SSL EOF，属最常见假阴性）。
- 一个任意自注册会员账号（本站注册面免验证码），拿到：`x-auth-token`、`x-device-id`、`webPublicKey`（做 SM2 加密）。
- SM2 工具：导出 `sm2_encrypt(data, pub, mode, with_04=True)` 与 `sm2_decrypt(hex, priv, mode)`。
- 请求头族（缺 `app-info` 会落 302，缺 `x-tenant-code` 会串租户/无权）：
  ```
  accept: application/json, text/plain, */*
  content-type: application/json;charset=UTF-8
  lang: zh_CN
  x-tenant-code: <租户码，本目标实测用 LJTY>
  x-auth-token: <会员 token>
  x-timestamp: <毫秒时间戳>
  x-device-id: <注册时原值>
  x-app-version: 2.5.1
  x-channel: H5
  app-info: {"os":"Android","channel":"ZH9B","clientVersion":"1.0.0"}
  ```

## 2. 静态还原：从 bundle 符号反推真实 URL（可离线，零请求）

SvelteKit/Vite 打包后业务模块常只留别名 import，真实 URL 在共享 chunk 里。三步：

```bash
# 2.1 取主站 HTML，定位 entry/懒加载 js（SvelteKit 一般为 /_app/immutable/nodes/<n>.<hash>.js 与 chunks_<hash>.js）
curl -sk --noproxy '*' -A "$UA" https://<target>/ -o root.html
grep -oE '/(_app/immutable/)?(nodes|chunks)_[A-Za-z0-9]+\.[A-Za-z0-9]+\.js' root.html | sort -u

# 2.2 在返水相关 nodes 文件里找 import 映射（示例）
#     import{aQ as Ja,aR as Qr,aS as Jr,aT as $r}from"./chunks_CvOGNKwj.js"
grep -o 'import{[^}]*}from"\./chunks_[A-Za-z0-9]*\.js"' nodes_*.js

# 2.3 到该 chunk 里找导出映射与定义体
#     导出：ye as aQ, Te as aR, le as aS, Ve as aT
python3 - <<'PY'
s=open('chunks_<hash>.js',encoding='utf-8',errors='replace').read()
for pat in ['rebate/series','rebate/cashing/prize/amount','rebate/cashing/prize/all','rebate/config']:
    i=s.find(pat); print('===',pat,i); print(s[max(0,i-220):i+60].replace('\n',' '))
PY
```

判据：每个符号的定义体里出现 `/LIVE-MEMBER/rebate/...` 字面量，且调用的是 GET 封装（本目标 `t0`）而非 POST 封装（`ax`）。

**同时必须看调用点实参**——这是判断「客户端能否控金额」的唯一依据：

```bash
python3 -c "
s=open('nodes_<hash>.js',encoding='utf-8',errors='replace').read()
i=s.find('Jr(');print(s[max(0,i-400):i+200])"
```
本目标实测：调用点实参为 `{}`，仅 `je = se > 0` 控制按钮可点，**无任何金额字段参与请求**。

## 3. 动态复核：读侧打通（判活）

SM2 加密 query 的提交形态：**明文 query string 整段 SM2 加密后，以 `?<enc>&0=<enc>` 双参数提交**（两个参数同值）。

```python
# 3.1 基线：会话有效 + 零余额（后续任何余额变化才可判）
GET /clientapi/LIVE-ACCOUNT/getAccountBalance
#   期望 200 + response-encrypt:true + data="0.000"
GET /clientapi/LIVE-ACCOUNT/getAccount
#   期望 200，六源全 "0.000"：sumRebate/sumRolling/sumReward/sumActivity/sumOperatorAdd/sumOperatorSubtract

# 3.2 主判据：返水档位读侧（真实键集只有一个 type）
raw_q = "type=3"
enc   = sm2_encrypt(raw_q.encode(), webPublicKey, 1, with_04=True)
GET /clientapi/LIVE-MEMBER/rebate/series?{enc}&0={enc}
#   期望：200 + response-encrypt:true，解密后 items 非空
```

实测回包（解密后，节选）：

```json
{"success":true,"code":"200","items":[
 {"lotteryId":"1200","lotteryName":"PG电子","type":3,"setType":0,
  "backRate":"0.800","betCount":"0","nextBackRate":"1.500",
  "nextBetCount":"2000000.00","estimatedAmount":"0"},
 {"lotteryId":"700","lotteryName":"JDB电子"},
 {"lotteryId":"1300","lotteryName":"PP电子"},
 {"lotteryId":"1504","lotteryName":"DB电子"},
 {"lotteryId":"1600","lotteryName":"CQ9电子"}]}
```

命中即证明：路由已挂载、鉴权与会话链路正常、真实业务档位实体可读。

## 4. 判据 / 反判据

- **成立**：`rebate/series` + SM2 加密 query `{type:"3"}` → 200 + `response-encrypt:true` + items 非空且字段为真实档位（backRate/betCount/estimatedAmount）。
- **证伪**：同样请求回 400/422 或 items 为空 → 本结论不成立（实测未出现）。
- **不要**：把 `prize/amount`、`prize/all`、`config` 三包的超时当成「不存在」。本条中这三包因批次 120s 硬超时 + 后台进程未回吐日志而**未观测**，属未测非阴性；返水能否真正结算入账仍待单独实测。

## 5. 失败时的常见原因（按命中率排序）

1. **自造键集/方法错误被误判成「路由未挂载」**：历史轮次曾因自造键集与错误方法拿到 400，据此判定该族不可达；实际按前端真实键集 `{type:"3"}` + GET 一发即 200 + items 非空。**先还原契约再判死**。
2. **走了代理**：平台/本机代理出口对该目标 SSL EOF 或改写响应。必须 `requests.Session().trust_env=False` 或 `curl --noproxy '*'`。
3. **query 没加密 / 加密后没按双参数拼**：必须 `?<enc>&0=<enc>`；只拼一个参数或直接明文 `?type=3` 会被拒。
4. **少了头族**：缺 `x-tenant-code` 串租户或 302；缺 `app-info` 落 302；`x-device-id` 必须用注册原值，重新生成会被判设备异常。
5. **用了 POST**：返水四叶全是 GET（POST 封装是另一个函数 `ax`），POST 会得到与「路由不存在」难以区分的方法错误。

## 6. 复现产物

- 原始回显逐条落盘：`/root/artex/data/tasks/171/shared/rebate_true_route.jsonl`（含 `ENV` 200 平台配置、`BAL_PRE` data="0.000"、`ACCT_PRE` 六源全 0、`R1_series_type3` 200 + items 非空）
- 静态解析对象：本任务下载的 SvelteKit bundle（`nodes_69.DExrkEGU.js` / `chunks_CvOGNKwj.js` / `chunks_3rY1LBOV.js`）
- 复现脚本：`i70483/rb.py`（请求封装 + SM2 query + 响应解密）、`i70483/s1.py`（基线）、`i70483/s2.py`（四叶读侧）