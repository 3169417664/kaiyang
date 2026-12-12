# 公开 npm scope 包：内部 monorepo 源码 + Nx Cloud CI Access Token 泄露

> 关联条目：kb id=1316（Nx Cloud 令牌识别与 workspace-status 只读验证法，通用方法论）；本条记录的是「从公共 npm 包取证 → 得到源码与 CI 凭据 → 判定令牌死活」的完整链路与本次实例结论。

## 一、前置条件

- 目标品牌在公共 npm 有自己的 scope（`@brand/*`、`@brand-pro/*`、`@brand-internal/*` 等），且内部工程用 Nx 构建。
- 无需任何账号、Cookie、Token；只需能访问 `registry.npmjs.org`。
- 执行机若有系统代理，所有命令加 `--noproxy '*'`，否则回显可能来自代理而非 registry。

## 二、操作步骤

### 1) 枚举 scope 下的公开包

```bash
# 关键词/品牌名搜索
curl -s --noproxy '*' 'https://registry.npmjs.org/-/v1/search?text=<brand>&size=50' \
  | jq -r '.objects[] | [.package.name,.package.version,.package.date] | @tsv'
# 已知 scope 时直接列
curl -s --noproxy '*' 'https://registry.npmjs.org/-/v1/search?text=scope:<scope>&size=250' \
  | jq -r '.objects[].package.name'
# 单包元数据（拿 tarball 与 maintainer）
curl -s --noproxy '*' 'https://registry.npmjs.org/@<scope>%2f<name>' \
  | jq '{latest:.`dist-tags`.latest, tarball:.versions[."dist-tags".latest].dist.tarball, maintainers}'
```

### 2) 下载并解包 tarball

```bash
curl -s --noproxy '*' <tarball> -o p.tgz
mkdir -p p && tar xzf p.tgz -C p
find p/package -maxdepth 2 | head -50
```

判据：tarball 里出现 `nx.json` / `.github/` / `Dockerfile` / `src/` / `example.env` 这类**本不该随库分发的工程文件**，即说明发布流程把整个 monorepo（或其子集）原样打了包。

### 3) 取证一：nx.json 里的 Nx Cloud Access Token

```bash
jq '.tasksRunnerOptions.default.options.accessToken // .nxCloudAccessToken' p/package/nx.json
# 常见形态：base64("<workspace-uuid>|read-write")
echo '<b64>' | base64 -d
```

- 权限位 `read-only` / `read-write`；`read-write` 意味着可读**并写**远端构建缓存（缓存里通常有构建产物与配置片段），属供应链投毒面。
- `nx.json` 也可能直接写明文 `<uuid>|read-write`，或放在 `nxCloudAccessToken` 字段。

### 4) 取证二：令牌是否还活着（不要跳过）

```bash
curl -s -D - --noproxy '*' \
  -H "authorization: <workspace-uuid>|read-write" \
  https://cloud.nx.app/nx-cloud/executions/workspace-status
```

| 回显 | 判定 |
|---|---|
| `200` + 工作区/缓存信息 | 令牌有效 → 可继续只读核对运行记录（写缓存属破坏性动作，需授权） |
| `401` + `A workspace could not be found with the provided CI Access Token` | 工作区已删除 / 令牌已轮换吊销 → **不可用** |
| `401` + 其他文案 | 头格式或端点错误，先用裸令牌头（不是 `Bearer`）重试 |

坑：`Bearer` 形式、`/runs/start`、`/executions/start` 三种变体在令牌失效时同样 401，不能只看一种；反过来若四种全 401 而令牌来源可信，结论是失效，不是「端点写错」。详见 kb id=1316。

### 5) 取证三：源码与部署拓扑的结构化提炼

```bash
# env 模板：键名 = 角色模型（哪些私钥/合约地址/RPC）
grep -rhE '^[A-Z0-9_]+=' p/package/packages/*/example.env p/package/packages/*/env.example 2>/dev/null | cut -d= -f1 | sort -u
# CI：镜像仓库 + 认证方式 + 部署工具
grep -rnE 'gcr.io|docker push|google-github-actions|credentials_json|kapp|ytt' p/package/.github | head -30
```

## 三、判据与结论分级

| 证据 | 结论 |
|---|---|
| 包公开可下载 + 内含 `nx.json` accessToken | 凭据泄露成立（即便令牌已失效，历史泄露事实成立） |
| tarball 内含内部服务 `src/`、Dockerfile、CI workflow | 内部架构与代码泄露成立 |
| `workspace-status` 返回 200 | 令牌可用 → 危害升级为供应链（缓存读写） |
| `workspace-status` 返回 401 | 令牌失效 → 降级为 info-leak + 侦察面，**不得写成可接管/可投毒** |
| `example.env` / `env.example` 值全为空 | 未泄露活私钥，不要据此声称「拿到出金私钥」 |

## 四、本次实例（2026-11-11，task#71 / finding_id=739）

- 包：`@metawin-pro/keepers@0.1.0`，2023-08-02 发布，maintainer `camdengrieh`，174 个文件（tgz 200,992 字节，解包约 768 KB）。
- `nx.json`：`tasksRunnerOptions.default.options.accessToken` 为 base64 编码的 Nx Cloud CI Access Token，解码形状 `<workspace-uuid>|read-write`（原值已按凭据红线脱敏，不入库）。
- 令牌实测：`GET https://cloud.nx.app/nx-cloud/executions/workspace-status` → **HTTP/2 401**，`server: Ktor/production`，`Invalid Credentials (CI Access Token): A workspace could not be found with the provided CI Access Token.`；`Authorization: Bearer` 形式、`POST /nx-cloud/runs/start`、`POST /nx-cloud/executions/start` 三种变体同结论。→ **令牌已失效**。
- 泄露内容（源码侧，真实可用作侦察）：
  - `packages/swaps-keepers`（价格喂价 keeper，`SIGNING_PRIVATE_KEY` → `FastPriceFeed` 的 `isUpdater`）
  - `packages/swaps-prices`（WebSocket + HTTP 价格服务）
  - `packages/swaps-order-keeper`（订单 keeper，`PRIVATE_KEY` → `PositionManager.isOrderKeeper`；依赖 `DB_URL` 数据库）
  - `packages/swaps-liquidator`（清算 keeper，`LIQUIDATOR_PRIVATE_KEY` → `PositionManager.isLiquidator`）
  - `packages/swaps-js`（共享 SDK/ABI）
  - `.github/actions/*/action.yaml`：`google-github-actions/auth@v0` + `credentials_json`（GCP SA key 由 secret 注入，**未随包泄露**）→ `gcloud auth configure-docker` → `docker push gcr.io/<project-id>/<app>:$GITHUB_SHA`；配套 `vmware-tanzu/carvel-setup-action`（ytt/kapp）→ 部署形态为 GKE + GCR + Carvel。
  - `example.env` / `env.example`（keepers、order-keeper、liquidator 三份）键齐全但**值全部为空**，未含活私钥。
- 危害定级：low。公开 CI 凭据（已失效）+ 内部工程材料泄露，价值在于架构侦察：合约角色、DB 依赖、镜像仓库与部署工具链、GCP 项目结构线索；不构成可直接接管路径。
- 证伪条件：若同一令牌在 `workspace-status` 返回 200 且带回工作区信息，则「已失效」判断不成立，须升级评估。

## 五、后续延伸方向

1. 用泄露源码里的合约地址变量名 / ABI 去链上核对 keeper 角色持有地址，再判断是否存在未轮换的旧私钥（需注意合规边界，不得动用他方资金）。
2. 沿同一 scope 与其他品牌相关 scope（`@brand-pro/*`、`@brand/*`）继续枚举历史版本，密钥常在旧版本里；`npm view <pkg> versions` 后逐版本拉 tarball 比对。
3. CI 侧：即使 Nx Cloud 令牌失效，GitHub Actions 的 `secrets.GCP_SA_KEY` 仍是重点——从其他泄露面（公开仓库、Bitbucket、备份）找同名 secret。

## 六、修复建议

1. Nx Cloud 控制台吊销/轮换令牌，确认历史令牌不可恢复；CI 改用 `NX_CLOUD_ACCESS_TOKEN` 环境变量注入，禁止写进仓库文件。
2. 从 npm 撤包或发新版本删除 `nx.json` 的 accessToken 与无关工程文件（`.github/`、`tools/`、`example.env`）。
3. 发布前加 secret 扫描门禁（gitleaks / detect-secrets），并对该 npm 组织全部历史版本做一次审计。
