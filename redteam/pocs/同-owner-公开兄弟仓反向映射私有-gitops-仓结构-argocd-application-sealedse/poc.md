# 目标私有仓拿不到时，从同 owner 的公开兄弟仓反向映射 GitOps 私有仓结构（ArgoCD/SealedSecret 模板 + 租户命名规范）

## 一句话

目标私有仓匿名全 404 **不能**证明"它不存在"——GitHub 对「私有」与「不存在」匿名返回同一个 404。但当同一 owner 名下存在大量公开仓时，这些**兄弟仓的发布脚手架**会把私有仓的目录结构、ArgoCD Application 字段模板、SealedSecret 命名规范完整交出来，让后续任何一次凭据获取都能**零猜测**落到具体路径上。

**这是结构级泄露，不是密钥泄露**：`SealedSecret.spec.encryptedData` 是 RSA-OAEP + AES-GCM 密文，无私钥不可解；且已验证公开面全历史无控制器私钥、无 `.pem`/`.key`/`id_rsa`/`state.json`、无明文 `DATABASE_URL`/`ADMIN_PASSWORD`/`ghp_`/`sk-` 等。

## 前置条件

- 任意联网主机 + `curl` / `git`，**无需 GitHub 账号或令牌**（匿名只读）。
- 知道目标 owner（组织名/用户名），或能从一个泄露的品牌域名反查出 owner。
- 目标 owner 名下存在公开仓（本例 240 个）。
- 全程 `--noproxy '*'` 匿名只读；**零凭据、零 push、零 fork**。
- 注意匿名配额：`api.github.com` 未认证 **60 次/小时**；列表分页 `per_page=100`。

## 步骤

### S1 先判"私有 vs 不存在"——单看 404 不够

```bash
OWNER=<owner>; REPO=<target-repo>
UA='<ARTEX_UA>'

# ① 单仓：私有与不存在都回 404，同一 body
curl -sS --noproxy '*' -m 25 -A "$UA" -H 'Accept: application/vnd.github+json' \
  "https://api.github.com/repos/$OWNER/$REPO"
# → HTTP/2 404 {"message":"Not Found","documentation_url":"...","status":"404"}

# ② 网页端与 git 协议双印证（仍是同一个"看不到"）
curl -sS --noproxy '*' "https://github.com/$OWNER/$REPO" | grep -c 'Page not found'
GIT_TERMINAL_PROMPT=0 git ls-remote "https://github.com/$OWNER/$REPO.git"

# ③ 关键：拿 owner 的公开仓清单，看它是否"在别处被真实引用"
curl -sS --noproxy '*' "https://api.github.com/users/$OWNER" | jq '{login,public_repos}'
for P in 1 2 3; do
  curl -sS --noproxy '*' "https://api.github.com/users/$OWNER/repos?per_page=100&page=$P"
  sleep 1
done | jq -r '.[].name' | sort -u > public_repos.txt
grep -Fx "$REPO" public_repos.txt && echo "在公开列表里" || echo "不在公开列表（私有或已删）"
```

**判"真私有"的决定性证据是外部引用**，不是状态码。本例从**另一台服务（部署平台）的部署日志**里拿到：

```
Cloning into '/tmp/deploy-<app>-<rand>/fleet'...
To https://github.com/<owner>/k8s-fleet.git
 ! [rejected]        HEAD -> main (fetch first)
error: failed to push some refs to 'https://github.com/<owner>/k8s-fleet.git'
```

⇒ 该仓**真实存在且被 PAT 可写**（日志里能看到 `GITHUB_TOKEN` + `GIT_ASKPASS x-access-token` 的用法），匿名 404 是私有态而非删除。其余几个仓拿不到同类证据时，只能定性为**"不公开"**，不要写成"私有且存在"。

### S2 在公开兄弟仓里捞发布脚手架（真正的产出）

```bash
mkdir -p clones && cd clones
for R in $(head -20 public_repos.txt); do
  GIT_TERMINAL_PROMPT=0 git clone --depth 1 -q "https://github.com/$OWNER/$R.git" 2>/dev/null
done

# ① ArgoCD Application（发布拓扑模板）
find . -path '*/.git' -prune -o -name '*.yaml' -print \
  | xargs grep -l 'kind: Application' 2>/dev/null

# ② SealedSecret（Secret 命名规范与键名）
find . -path '*/.git' -prune -o -name '*.yaml' -print \
  | xargs grep -l 'kind: SealedSecret' 2>/dev/null

# ③ kustomize 目录结构（私有仓的镜像结构）
find . -path '*/.git' -prune -o -type d -name overlays -print
```

实例产出（这些都是**逐字段完整、可直接照抄**的模板）：

**6 份 ArgoCD Application**（`<repo>/deploy/argocd/*.yaml` 或 `deploy/k8s/argocd/application.yaml`）：

```yaml
apiVersion: argoproj.io/v1alpha1
kind: Application
metadata:
  name: <app>
  namespace: argocd
  finalizers: [resources-finalizer.argocd.argoproj.io]
spec:
  project: default
  destination: {namespace: <app>, server: https://kubernetes.default.svc}
  source:
    repoURL: https://github.com/<owner>/<repo>.git
    targetRevision: main
    path: deploy/k8s/overlays/prod
  syncPolicy:
    automated: {prune: true, selfHeal: true}
    syncOptions: [CreateNamespace=true]
```

**4 份完整 SealedSecret**（`metadata.name` / `metadata.namespace` / `spec.encryptedData` 键 / `spec.template` 全含）：

```yaml
apiVersion: bitnami.com/v1alpha1
kind: SealedSecret
metadata: {name: cloudflare-api-token-secret, namespace: <app>}
spec:
  encryptedData:
    api-token: AgA6QWgZx3cQ78ulnUQT6/XoP7KIujXatSPd8Zj5A7mq3w84D/1GSA4USfRsATgQE01+…   # ~600B 密文
  template:
    metadata: {name: cloudflare-api-token-secret, namespace: <app>}
```

同法还有 `<app>-registry`（键 `.dockerconfigjson`，`type: kubernetes.io/dockerconfigjson`）、`<app>-registry-auth`、容器编排平台的 `*-fleet-ghcr`（键 `.dockerconfigjson`，`template.metadata.labels` 带 `app.kubernetes.io/name` + `part-of`）。

### S3 用 GitHub 现成字段反推私有仓的目录与命名规范

SealedSecret 的 `metadata.name` 不是随便起的 —— 它通常等于 **Secret 名**，而 Secret 名又会出现在部署清单的 `secretKeyRef.name` / `envFrom.secretRef.name` 里。把三条线索交叉：

```bash
# ① 从部署平台源码/日志里捞私有仓路径字面量
grep -rhoE "tenants/[A-Za-z0-9._-]+/[A-Za-z0-9._-]+\.yaml" clones/ 2>/dev/null | sort -u

# ② 从部署平台 API 的项目清单里捞每个租户的 Secret 名
jq -r '.projects[] | "\(.slug)\t\(.envKeys|join(","))"' projects.json | grep -v '\t$'

# ③ 从 deployment manifest 里捞 secretKeyRef / envFrom 的 name
jq -r '.. | .secretRef?.name? // empty' dep_*.json | sort -u
jq -r '.. | .secretKeyRef?.name? // empty' dep_*.json | sort -u
```

实例结果：私有仓 `k8s-fleet` 的目录规范被还原为

```
tenants/<tenant>/10-<tenant>-env.sealed.yaml     # 环境变量 Secret
tenants/<tenant>/<...>-<tenant>-<pay>-key.sealed.yaml   # 支付通道专用
```

对应 Secret 名 `<tenant>-env` / `<tenant>-<pay>-key`；ArgoCD Application 的 `source.path` 为 `tenants/<tenant>`。

**价值定位**：这不是"多泄露了一点配置"，而是把后续攻击从"猜路径"变成"抄路径"。任何一次拿到 sealed-secrets 控制器私钥（或部署平台的 `GITHUB_TOKEN`）之后，可以**零猜测**地直接定位并解封目标租户的全部生产 Secret。

### S4 危害边界的自证（别夸大，也别漏判）

```bash
# 全历史检索明文凭据与私钥（12 仓全树，排除 .git/node_modules）
grep -rInE 'ADMIN_PASSWORD|CARD_ENCRYPTION_KEY|SESSION_SECRET|DATABASE_URL|postgres(ql)?://|api_auth_token|ghp_[A-Za-z0-9]{20,}|sk-[A-Za-z0-9]{20,}|PRIVATE_KEY' clones/ \
  --exclude-dir=.git --exclude-dir=node_modules

# 全历史路径扫描私钥/状态文件
for R in clones/*/; do
  git -C "$R" log --all --name-only --pretty=format: 2>/dev/null
done | sort -u | grep -iE '(^|/)\.env($|\.)|state\.json$|\.pem$|\.key$|id_rsa|\.p12$|sealed.?key|master\.key'

# 提交深度（脚手架快照 vs 真实运营历史）
for R in clones/*/; do echo "$R $(git -C "$R" rev-list --count HEAD)"; done
```

实例结果：两轮均**零输出**；只有 `.env.development` / `.env.production`，内容为四个 `NEXT_PUBLIC_*` 公开变量；12 仓 `rev-list --count HEAD` 均为 **1**（单 commit 脚手架快照，无运营历史）。⇒ 可以确定地说"无明文密钥、无控制器私钥、无运营历史"，把结论锁在"结构白盒"。

**通道限制也要记**：匿名 GitHub code search 直接 `401 {"message":"Requires authentication"}` ⇒ 不能靠搜索引擎跨仓找 `tenants/<tenant>` 字面量，只能靠 clone 后本地 grep。

## 判据汇总

1. 目标仓匿名 404，且**在公开列表里找不到**（第一层）；
2. 有**外部引用证据**（部署日志/源码/CI 配置里出现该仓 URL 且带写操作）⇒ 定性为"私有且存在"；无此类证据只写"不公开"；
3. 公开兄弟仓里能捞到 `kind: Application` 与 `kind: SealedSecret` 的**逐字段完整** YAML（不是片段）；
4. 这些模板的 `namespace`/`name` 与私有仓的租户命名规范能对应上（交叉 ①私有仓路径字面量 ②项目清单的 envKeys ③deployment 的 secretRef 名）；
5. S4 的明文凭据/私钥扫描**零命中**，且确认无运营历史 ⇒ 结论必须是"结构泄露"而非"密钥泄露"。

## 失败时的常见原因

| 现象 | 原因 / 处置 |
|---|---|
| 把所有 404 都当"仓库不存在" | GitHub 对私有与不存在匿名同码；必须找外部引用证据 |
| `api.github.com` 429 / 403 | 匿名 60 次/小时；加 `sleep 1`，或改用 `github.com/<owner>?tab=repositories` 网页分页 |
| `git clone` 挂住等输入 | 必须 `GIT_TERMINAL_PROMPT=0`，否则遇私有仓会卡在用户名提示 |
| 公开仓里搜不到 Application/SealedSecret | 该 owner 的公开仓是纯应用仓（无 deploy 目录）；换有 `deploy/`/`k8s/`/`argocd/` 的仓 |
| SealedSecret 里 `encryptedData` 看着像 base64 就想"解一下" | 它是 RSA-OAEP+AES-GCM 密文，无私钥不可解；base64 解码只会得到二进制垃圾 |
| 想把 `NEXT_PUBLIC_*` 当凭据 | 这些是构建期公开变量，浏览器可见；不算泄露 |
| 匿名 code search 401 | 正常：GitHub 代码搜索需认证；只能 clone 后本地 grep |
| 单 commit 仓库里翻历史找密钥 | 单 commit 快照没有历史；`rev-list --count HEAD = 1` 时别再翻 |

## 影响（如实）

- **结构白盒**：给出私有 GitOps 仓的目录规范（`tenants/<tenant>/10-<tenant>-env.sealed.yaml`）、Secret 命名（`<tenant>-env` / `<tenant>-<pay>-key`）、ArgoCD Application 逐字段模板。
- **放大后续凭据的价值**：一旦拿到 sealed-secrets 控制器私钥或部署平台 token，可从"需要摸索"变为"一条命令定位并解封"。
- **不构成**：密钥泄露、凭据获取、集群访问。公开面 `encryptedData` 全为密文，全历史无控制器私钥/无明文 env。

## 修复建议

- 私有仓与公开仓**不要共用同一 owner**（用独立 org 承载基础设施仓），避免"公开兄弟仓"泄露私有仓的命名与模板；
- SealedSecret 的 `metadata.name`/`namespace` 本身即信息，公开仓里应使用与生产**不同的**命名；
- 定期对公开仓做全历史密钥扫描（`git log --all --name-only` + 字面量 grep），把"单 commit 脚手架"也纳入。