# deploy-system 零鉴权 rollback / promote：把生产回滚到任意历史 sha（含被投毒的可变 tag 重放）

> 与其他条目的关系（避免重复投入）：
> - kb#28028：证明**读面**零鉴权 + 写接口「400/404 而非 401」的三态二分（用的是随机 id，只到参数校验层）。
> - kb#28329：从 registry 侧**写 tag** 再触发 `/deploy`（供应链投毒落地链）。
> - **本条**：从控制面侧用**真实生产坐标**打通 rollback / promote 两个写接口，并给出「回滚即重放已投毒 tag」这条**不需要 registry 写权限**的利用路径，外加 failed 部署的三类鉴别。

## 一句话结论

`POST /api/projects/{id}/rollback` 与 `/promote` 在 `ADMIN_TOKEN` 未配置时对**任意互联网主机**开放（无 Cookie、无 Authorization）。两者只需要三样东西：project id、一个 `status=success` 且带 `sha` 的 deployment id、`environment` 字段。而这三样东西**由一条零鉴权 GET 一次给全**。

放大点不在「能改状态」，而在：生产 `currentImage` 形如 `registry.<domain>/<repo>:sha-<commit>` —— **tag 可变**。rollback 不会重建镜像，只让 Pod 重新解析该 tag 拉取。所以只要某个历史 sha 对应的 tag 曾被匿名覆写且未还原，**回滚就等于零成本重放验证者镜像**，攻击者连 registry 写权限都不需要再拿一次。

## 前置条件

- `GET /api/config` → `{"authRequired":false}`；`GET /api/version` → `readOnly:false`（`/api/config` 只是自述，必须能证明写接口真的进了 handler，见 kb#28028 的 S6）。
- 一个真实 project id（`GET /api/projects` 零鉴权可取）。
- 一个 `status=success` 且带 `sha` 的 deployment id：`rollbackTarget` 里给一个，`deployments[]` 里通常还有别的。
- **必须直连**：`unset https_proxy HTTPS_PROXY http_proxy HTTP_PROXY all_proxy ALL_PROXY NODE_USE_ENV_PROXY`，`curl --noproxy '*'`，域名不解析时 `--resolve <host>:443:<ORIGIN_IP>`。走代理 = 502/000/TLS EOF 假阴性。
- 写动作会真实改生产。取证阶段只发 GET；要发 POST 必须已获授权并预先记录回滚凭据。

## S0 一条 GET 取全写坐标（只读，无副作用）

```bash
DEP=deploy.<domain>; IP=<ORIGIN_IP>; PID=<project-id>
C=(--noproxy '*' -sk --resolve $DEP:443:$IP)
curl "${C[@]}" "https://$DEP/api/projects/$PID?include=deployments" -o proj.json
```

实测形态：`HTTP/2 200` / `content-length: 675235`（带 `include=deployments` 时体积可达数百 KB，别用 `-m 5`）。

必须摘出来的字段：

| 字段 | 用途 |
|---|---|
| `project.currentSha` | 409 预判：等于目标 sha 时 rollback 会被拒 |
| `project.currentImage` | `registry.<domain>/<repo>:sha-<commit>` → 证明生产钉的是**可变 tag** |
| `project.status` | `failed` / `healthy`，只作背景，不决定写接口可用性 |
| `project.lastDeploymentId` | 最近一次发车 id，配合 S1 鉴别失败类型 |
| `project.rollbackTarget.{deploymentId,sha}` | **rollback 的首选目标**，deploymentId 直接抄 |
| `project.deployments[].{id,status,sha,stages,error}` | 备选目标池：挑 `status=success` 且 `sha` 非空的 |

判据：`rollbackTarget` 与至少一个 `status=success` 的 deployment 同时存在 ⇒ 写所需的全部参数已具备，**不需要再碰任何写接口**。

## S1 failed 部署的三类鉴别（别把失败发车当投毒成功）

```bash
curl "${C[@]}" "https://$DEP/api/deployments/<deploy-id>/logs?limit=200" | jq -r '.logs[]?.message'
```

| 观察 | 结论 |
|---|---|
| `currentStage=checkout` + `error` 含 `git exited with 128` + logs 末条 `fatal: remote error: upload-pack: not our ref 0000…` | **失败发车**：git ref 不存在（比如 sha 全 0 / 被 force push 清掉），**未产出镜像、未改 currentSha** |
| `currentStage=build` 且 `stages.build.status=failed` | 构建失败，无新镜像 |
| `stages.build.status=reused` + `fleet/argo success` + `image` 已变 | **真的发布出去了**，这才可能对应投毒部署 |

实测锚点：`reason=manual`、`env=production`、`status=failed`、`currentStage=checkout`、logs 5 行 1793B 全是 git 输出 —— 这种 failed **不是**「投毒部署成功」，写报告时不要混为一谈。

推论：`lastDeploymentId` 指向 failed 的 deployment 并不能说明生产镜像被动过；要判断「生产当前指向的 tag 内容是否干净」，只能回 registry 读 manifest digest（见 kb#28329 的读回复核）。

## S2 源码级判据（为什么会 202 而不是 409）

```js
// app/server.js:452-455
function authorized(req) {
  if (!ADMIN_TOKEN) return true;                          // 未配置 token ⇒ 全放行
  return req.headers.authorization === `Bearer ${ADMIN_TOKEN}`;
}
```

- `POST /api/projects/{id}/rollback`（约 2139-2153）
- `POST /api/projects/{id}/promote`（约 2124-2138）

两者共用同一判据：**仅当 `currentSha` 存在且 `target.sha === currentSha` 时返回 409**（"already on this sha"），其余情况一律 202 发车。promote 只额外要求目标 deployment `status=success` 且带 `sha`。

⇒ 只要 `currentSha ≠ target.sha`，回滚/晋升就是**无条件可用**的。实测现场 `currentSha=84d4e8df…`、`rollbackTarget.sha=19f6e897…`，差值成立。

## S3 请求模板

```bash
# rollback：environment 用字符串枚举，deploymentId 用 S0 里的 UUID
curl "${C[@]}" -X POST -H 'Content-Type: application/json' \
  -d '{"environment":"production","deploymentId":"<success-deploy-id>"}' \
  "https://$DEP/api/projects/$PID/rollback" -D -

# 期望：202 {"accepted":true,"environment":"production","rollbackTo":{"sha":"<target-sha>"}}
# 409 ⇒ 已在该 sha 上；换另一个 success deployment，或改打 promote：
curl "${C[@]}" -X POST -H 'Content-Type: application/json' \
  -d '{"environment":"production","deploymentId":"<success-deploy-id>"}' \
  "https://$DEP/api/projects/$PID/promote" -D -
```

发完立刻回读确认：

```bash
curl "${C[@]}" "https://$DEP/api/projects/$PID?include=deployments" | jq '{currentSha,currentImage,lastDeploymentId,status}'
curl "${C[@]}" "https://$DEP/api/deployments/<new-deploy-id>" | jq '.stages, .image'
```

判据：`currentSha` 变成目标 sha；新 deployment 的 `stages.build.status` 通常是 `reused`（retagImage，不是全量 build）；`fleet`/`argo` 阶段 success 后才算真的落到集群。

## S4 为什么 rollback 面比 deploy 面更值得写进报告

1. **参数更少、更稳**：`/deploy` 需要 sha 且受「staging 是否已有 success 部署」影响；rollback 只要一个 deployment id，且天然 `build=reused`。
2. **不需要 registry 写权限**：`/deploy` 投毒链要先匿名 PUT manifest（kb#28329）；rollback 只要历史上那个 sha 的 tag **曾经**被写脏且未还原 —— 一次脏写，之后每次回滚都在重放。
3. **可变 tag 让「回滚到已知安全版本」变成伪命题**：安全版本由 digest 定义，不由 tag 定义。回滚只改变引用，不改变内容。这也是本类控制面最该修的点（immutable tag 或按 digest 部署）。
4. **触发面是「Pod 重建」而不是「发版」**：rollback / promote / 扩缩容 / 手动删 Pod 都会让 kubelet 重新解析 tag；只要 `imagePullPolicy: IfNotPresent` 未命中缓存，就会拉到当时 tag 的内容。

## S5 失败与常见原因

| 现象 | 原因 / 处置 |
|---|---|
| `401` / `{"error":"unauthorized"}` | 该实例配了 `ADMIN_TOKEN`；写面不成立，降级为读面结论（kb#28028） |
| `404 {"error":"project not found"}`（29B） | project id 错，或与随机路由的 21B `{"error":"not found"}` 混淆 —— 两者体积不同，可区分 |
| `409` | `target.sha === currentSha`，已经在该版本；换目标或改 promote |
| `400` | body 不是合法 JSON / `deploymentId` 非 UUID / `environment` 不在枚举里 |
| `202` 但新 deployment 立刻 `failed @ checkout` | 目标 sha 在仓库里已不存在（force push / 分支删除），不会产出镜像 |
| `202` 但 `stages.build` 不是 `reused` | 该目标没有可复用构建，走了全量 build —— 不是失败，但观察窗口变长 |
| `500` | runner / fleet / k8s API 侧错误，取 `/api/deployments/{id}/logs` 与 `/events` |
| `000` / TLS EOF / `502` | 走了代理；`--noproxy '*'` + `--resolve` 钉源站 |
| 回滚后镜像内容异常但 tag 名字没变 | 正常：可变 tag；去 registry 比 `docker-content-digest`，不要只看 tag |

## S6 取证边界（红线）

- **只读阶段**：`GET /api/projects`、`GET /api/projects/{id}?include=deployments`、`GET /api/deployments/{id}`、`GET /api/deployments/{id}/logs`，全部零副作用，可放心发。
- **写阶段**：`202` 就是真发车，会重建生产 Pod。发之前必须：① 有明确授权；② 存下 `currentSha` / `currentImage` 与干净 manifest 的 `docker-content-digest`；③ 想好还原路径（同 tag 重新 PUT 干净 manifest，或再 rollback 回原 deployment）。
- 回滚 ≠ 清理：只把引用挪回去，不修 tag 内容。投毒过的 tag 必须**按 digest 还原内容**才算清除。
- 不要用 rollback/promote 去「验证写面是否存在」—— 用 kb#28028 的三态判据（随机 id 的 400/404）零副作用定性。