# 私有仓「全历史」密钥取证：HEAD 干净 ≠ 历史干净

适用面：手上有一枚 GitHub PAT（最好 org 级 repo read），要一次性过筛整个组织的仓库。
最常见的高价值命中是 **`.env` 被提交过、后来又被删掉** —— 当前文件树里看不到，
但 blob 永远留在对象库里，任何有 read 权限的人都能取回。同理还有 `*.pem`、
`id_rsa`、`*secret*.json`、部署脚本里的硬编码 DSN。

---

## 1. 前置条件

| 项 | 要求 |
|---|---|
| 权限 | 对目标仓有 read（classic PAT `repo`，或 fine-grained `Contents: Read`）。只读即可，**不需要** admin |
| 网络 | 能到 `github.com:443`（git 协议走 HTTPS）。有 mitm 代理时必须 `--noproxy '*'` / 清空 `*_proxy` |
| 工具 | `git >= 2.19`（partial clone 支持）、`python3` |
| 服务端 | GitHub 支持 `--filter=blob:none`；自建 GitLab 若关闭 partial clone，退回 `--mirror`（流量大） |
| 预算 | 单仓 `--filter=blob:none` 通常几十 KB～几 MB；本例 707 个路径 / 11 个候选 blob 只取了 0.12MB |

**token 处理红线**：只经 `GIT_ASKPASS` 注入。不要 `git clone https://user:token@github.com/...`，
token 会进 argv（`ps` 可见）、进 `.git/config`、进 shell history。

```bash
# askpass.sh（chmod 700）
#!/bin/bash
case "$1" in
  *sername*) printf '%s' "x-access-token" ;;
  *)         printf '%s' "$GH_TOKEN" ;;
esac
export GIT_ASKPASS=$PWD/askpass.sh GH_TOKEN='<REDACTED>' GIT_TERMINAL_PROMPT=0
```

---

## 2. 四步取证

### 步骤 1：裸克隆，只拉提交图（不拉 blob）

```bash
git clone --bare --filter=blob:none https://github.com/<org>/<repo>.git r.git
git --git-dir=r.git rev-list --all --count          # 提交数
git --git-dir=r.git for-each-ref --format='%(refname) %(objectname:short)'
```

`--filter=blob:none` 让所有 blob 变成「按需懒加载」，所以大仓也是秒级、几 MB 内。
`for-each-ref` 是必看的：本例只有 `refs/heads/develop`、没有 `main/master` ——
**clone 默认分支时容易漏掉 develop 上的历史**，判据里必须显式确认非默认分支也被覆盖。

### 步骤 2：枚举每个 commit 的变更 blob（含已删除文件）

```bash
git --git-dir=r.git log --all --raw --no-abbrev --format='CE:%H' | grep -E '\t\.env'
```

- `--all`：覆盖所有 refs（含 develop / tags），只用默认分支会漏。
- `--raw --no-abbrev`：输出完整 blob sha。**不要用 `--stat` / 默认缩写**，40 位 sha 缩成 7 位后无法直接 `cat-file`。
- 删除提交（`D .env`）的新 sha 是全 0，真正的旧 blob sha 由**上一条**记录给出 —— 所以按顺序解析，别只看带 `D` 的那行。

典型轨迹：

```
A .env  commit 59469b91 → blob 9dcb7c3612…
M .env  commit 300f8a97 → blob f17a6b16e7…
D .env  commit 58e0b564 → 全 0（文件从此消失）
```

### 步骤 3：单点取 blob 原文

```bash
git --git-dir=r.git cat-file blob f17a6b16e76e696ccc2c78273ebb59381a39ed45
```

只拉这一个对象，不触发整仓下载。批量时**不要用 `cat-file --batch`** ——
在 blob:none 克隆上它会串行化懒加载（实测 119 个 blob 要 202s）；
改 `xargs -P8` 逐个 `cat-file blob` 后 64 个 blob 只要 3.5s。

### 步骤 4：判定并脱敏

判据三条同时成立：

1. `clone_rc=0` 且 `rev-list --all` 覆盖了非默认分支 ⇒ 「全历史可读」成立；
2. 命中路径是真实键文件（`.env`、`*.pem`、`id_rsa`、`*secret*.json`），**不是 `.env.example` / 占位符**；
3. blob 原文 grep 到真实密钥形态：`mongodb+srv://<user>:<pass>@…`、`*_API_KEY=`、`*_PRIVATE_KEY=`、`BEGIN … PRIVATE KEY`、12/24 词助记词。

输出一律走指纹：`len=40 sha256_16=7f7570dcf483902b`。
**明文不打印、不落盘、不进报告**；同一口令在不同 blob 里用 sha256 前缀比对是否同源。

---

## 3. 本次实测结果（脱敏）

| 项 | 值 |
|---|---|
| 仓 / 分支 | 私有仓 `<org>/DZapALM`，仅 `refs/heads/develop` |
| 提交数 / 路径数 | 57 commits / 707 unique paths |
| 命中文件 | `.env` 两个版本（blob `9dcb7c3612…` 4 行、blob `f17a6b16e7…` 5 行），另有 4 个 `envConfig.ts` 仅引用 key 名 |
| HEAD 状态 | `.env` 已在 commit `58e0b564` 被 **D 删除**，`ls-tree -r HEAD` 无 .env ⇒ 只看当前文件必漏 |
| 库 | `mongodb+srv://<user>:<16位口令>@dzap.<cluster>.mongodb.net/alm?retryWrites=true&w=majority&appName=Dzap`（口令 sha256_16=`3ca3a4dfb0da0086`）；`alm` 是**第 5 个**未出现在既有 ZAP/APP/MAINNET/TESTNET 四条 DSN 中的库 |
| 三方 key | `UNMARSHAL_API_KEY` len=40 / `ALCHEMY_API_KEY` len=32 / `BLAST_API_KEY` len=36（各带 sha256_16） |
| 两版差异 | 后一版仅把前两键改名为 `UNMARSHAL_AUTH_KEY` / `ALCHEMY_AUTH_KEY`，**值与 DSN 完全相同** ⇒ 改名不构成轮换 |

**本轮未验活该 DSN**（未做 Atlas 鉴权连接）。所以本条的结论是「凭据已泄露、可被任何有仓读权限者取得」，
不是「该库现可读」。要升级为数据库权限，另按 kb#28970 的只读探测流程（`admin.command('ping')`
+ `list_database_names` + `list_collection_names`）逐条验，且**只读、串行、不导出记录**。

---

## 4. 失败时的常见原因

| 现象 | 根因 | 处理 |
|---|---|---|
| `remote: Repository not found` / `403` | PAT 无该仓权限，或 fine-grained 未勾 Contents:Read | 换身份；先 `GET /repos/<org>/<repo>` 看 `"private": true` 确认仓存在且能读 |
| clone 成功但 `.env` 一个都没命中 | 只看了默认分支；或仓用 `main` 而历史在 `develop` | `for-each-ref` 逐个分支确认；`log --all` 不要写 `--branches` |
| `grep` 一个有 sha 的都没有 | 用了 `--stat` 或默认缩写 sha | 必须 `--raw --no-abbrev` |
| `cat-file: could not get object` | 该 sha 是删除记录的「全 0」新 sha | 取同组的旧 sha（`M` 行第 3 列 / `D` 行第 3 列） |
| `cat-file` 很慢 / 卡住 | blob:none 克隆上 `--batch` 串行懒加载 | 改 `xargs -P8` 单对象取回，或先 `git fetch --refetch` 一次补齐 |
| 命中 `.env.example` | 路径白名单太宽 | 排除 `*.example` / `*.sample` / `*.template`，并用值形态（长度 + 字符集 + sha）二次确认 |
| 走了代理导致 TLS/EOF | 本机 mitm 代理 | `unset *_proxy` + `NO_PROXY='*'`，git 子进程环境里也要清 |

---

## 5. 脚本（gh_hist_scan.py）

```python
#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
私有/公开 GitHub 仓「全 refs 全历史」密钥扫描（只读，串行限速，不落凭据明文）

用法:
  export GH_TOKEN='<REDACTED>'            # 不进 argv/磁盘；无权限仓可省略
  python3 gh_hist_scan.py --repo org/repo
  python3 gh_hist_scan.py --repo-dir ./gh/repo.git      # 离线复用已有裸克隆
"""
import argparse
import hashlib
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor

PATH_RE = re.compile(
    r"(^|/)(\.env[^/]*|env\.ya?ml|\.envrc)$"
    r"|(^|/)[^/]*\.(pem|key|p8|p12|jks|keystore|ppk|asc|gpg)$"
    r"|(^|/)id_(rsa|dsa|ecdsa|ed25519)[^/]*$"
    r"|(^|/)[^/]*(key|keys|wallet|secret|credential|token)[^/]*\.(json|ya?ml|txt|ini|conf|toml|properties)$"
    r"|(^|/)\.(npmrc|netrc|git-credentials|pypirc|docker/config\.json)$"
    r"|(^|/)(\.?env)[^/]*$",
    re.I,
)

SECRET_RE = re.compile(
    r"mongodb(\+srv)?://[^\s\"']+"
    r"|postgres(ql)?://[^\s\"']+|mysql://[^\s\"']+"
    r"|(API_SIGNATURE|MESSAGE_SIGN|SIGNER|VERIFIER|SIGNING)[A-Z_]*PRIVATE_KEY\s*="
    r"|BEGIN (RSA|EC|OPENSSH|PGP) PRIVATE KEY"
    r"|service_account|\"private_key\"|\"client_email\""
    r"|(ALCHEMY|INFURA|QUICKNODE|BLAST|UNMARSHAL)[A-Z_]*KEY\s*="
    r"|AWS_SECRET_ACCESS_KEY|OPENAI_API_KEY|SLACK_(BOT_)?TOKEN"
    r"|epay|cronkey"
    r"|mnemonic|seedPhrase|seed_phrase",
    re.I,
)
KEYVAL_RE = re.compile(r"^([A-Za-z0-9_]+)\s*=\s*(.*)$")
DSN_USERINFO_RE = re.compile(r"(?i)\b([a-z][a-z0-9+.-]*://)([^/\s:@]+):([^/\s@]+)@")


def redact(s):
    """DSN 的 user:pass 段替换；其余形态截断。任何要打印/落盘的文本都过这里。"""
    s = DSN_USERINFO_RE.sub(lambda m: m.group(1) + "<user>:<pass>@", s)
    return s if len(s) <= 80 else s[:77] + "..."


def masked(s):
    v = s.strip().strip('"').strip("'")
    if DSN_USERINFO_RE.search(v):
        pw = DSN_USERINFO_RE.search(v).group(3)
        return "len=%d sha256_16=%s pass len=%d pass_sha256_16=%s" % (
            len(v), hashlib.sha256(v.encode()).hexdigest()[:16],
            len(pw), hashlib.sha256(pw.encode()).hexdigest()[:16])
    return "len=%d sha256_16=%s" % (len(v), hashlib.sha256(v.encode()).hexdigest()[:16])


def child_env(token=None, askpass=None):
    e = dict(os.environ)
    for k in ("HTTP_PROXY", "HTTPS_PROXY", "ALL_PROXY",
              "http_proxy", "https_proxy", "all_proxy"):
        e.pop(k, None)
    e["NO_PROXY"] = e["no_proxy"] = "*"
    e["GIT_TERMINAL_PROMPT"] = "0"
    if token and askpass:
        e["GIT_ASKPASS"] = askpass
        e["GH_TOKEN"] = token
    return e


def sh(args, env=None, timeout=900):
    p = subprocess.run(args, capture_output=True, timeout=timeout, env=env)
    return p.returncode, p.stdout, p.stderr


def make_askpass(tmpd):
    p = os.path.join(tmpd, "askpass.sh")
    open(p, "w").write('#!/bin/bash\n'
                       'case "$1" in\n'
                       '  *sername*) printf "%s" "x-access-token" ;;\n'
                       '  *) printf "%s" "$GH_TOKEN" ;;\n'
                       'esac\n')
    os.chmod(p, 0o700)
    return p


def enumerate(gd, env):
    rc, so, _ = sh(["git", "--git-dir", gd, "rev-list", "--all", "--count"], env)
    n = so.decode().strip() if rc == 0 else "ERR"
    rc, so, _ = sh(["git", "--git-dir", gd, "for-each-ref",
                    "--format=%(refname) %(objectname:short)"], env)
    refs = [x for x in so.decode(errors="replace").splitlines() if x.strip()]
    rc, so, se = sh(["git", "--git-dir", gd, "log", "--all", "--raw", "--no-abbrev",
                     "--format=CE:%H"], env, timeout=1800)
    if rc != 0:
        raise RuntimeError(se.decode(errors="replace")[:300])
    keep, paths, cur = {}, set(), ""
    for line in so.decode(errors="replace").splitlines():
        if line.startswith("CE:"):
            cur = line[3:].strip()
            continue
        if not line.startswith(":"):
            continue
        parts = line.split("\t", 1)
        if len(parts) != 2:
            continue
        meta = parts[0].split()
        if len(meta) < 5:
            continue
        sha, path = meta[3], parts[1]
        if not sha.strip("0"):
            continue                      # 删除记录的新 sha 为全 0，旧 sha 在前一条
        paths.add(path)
        if PATH_RE.search(path):
            keep.setdefault(sha, (path, cur))
    return keep, len(paths), n, refs


def fetch_blobs(gd, shas, env, par=8):
    """并行单对象取回：blob:none 上 --batch 会串行化，实测慢 60 倍。"""
    out = {}
    tmpd = tempfile.mkdtemp(prefix="bloblist_")

    def one(sha):
        rc, so, _ = sh(["git", "--git-dir", gd, "cat-file", "blob", sha], env)
        return sha, (so if rc == 0 and len(so) < 4 * 1024 * 1024 else None)

    with ThreadPoolExecutor(max_workers=par) as ex:
        for sha, body in ex.map(one, shas):
            if body:
                out[sha] = body
    shutil.rmtree(tmpd, ignore_errors=True)
    return out


def scan(repo, gd, env):
    keep, n_paths, n_commits, refs = enumerate(gd, env)
    objs = fetch_blobs(gd, list(keep.keys()), env)
    hits = []
    for sha, body in objs.items():
        path, commit = keep[sha]
        txt = body.decode("utf-8", errors="replace")
        greps = sorted({redact(m.group(0)) for m in SECRET_RE.finditer(txt)})
        if not greps:
            continue
        kv = []
        for line in txt.splitlines():
            m = KEYVAL_RE.match(line.strip())
            if m and SECRET_RE.search(m.group(1) + "=" + m.group(2)):
                kv.append("%s (%s)" % (m.group(1), masked(m.group(2))))
        hits.append({"path": path, "commit": commit, "blob": sha,
                     "size": len(body), "grep": greps, "keyvals": kv})
    return {"repo": repo, "commits": n_commits, "refs": refs,
            "unique_paths": n_paths, "keypath_blobs": len(keep),
            "fetched_blobs": len(objs), "hit_files": len(hits), "hits": hits}


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--repo")
    ap.add_argument("--repo-dir")
    ap.add_argument("--work", default="gh")
    ap.add_argument("--out", default="gh_hist_scan.json")
    a = ap.parse_args()

    token = os.environ.get("GH_TOKEN") or None
    tmpd = tempfile.mkdtemp(prefix="askpass_")
    env = child_env(token, make_askpass(tmpd))

    if a.repo_dir:
        gd, repo = a.repo_dir, os.path.basename(a.repo_dir).replace(".git", "")
    else:
        if not a.repo:
            sys.exit("need --repo or --repo-dir")
        repo = a.repo
        gd = os.path.join(a.work, repo.split("/")[-1] + ".git")
        rc, _, err = sh(["git", "clone", "--bare", "--filter=blob:none",
                         "--quiet", "https://github.com/%s.git" % repo, gd], env)
        if rc != 0:
            sys.exit("clone failed: %s" % err[:200])

    r = scan(repo, gd, env)
    print("[*] %s commits=%s refs=%d paths=%d keypath_blobs=%d hits=%d"
          % (r["repo"], r["commits"], len(r["refs"]), r["unique_paths"],
             r["keypath_blobs"], r["hit_files"]))
    for h in r["hits"]:
        print("  %-40s commit=%s blob=%s" % (h["path"], h["commit"][:12], h["blob"][:12]))
        for kv in h["keyvals"]:
            print("      %s" % kv)
    json.dump(r, open(a.out, "w"), indent=2, ensure_ascii=False)
    print("[+] saved ->", a.out)
    shutil.rmtree(tmpd, ignore_errors=True)


if __name__ == "__main__":
    main()
```

---

## 6. 拿到之后怎么接（同任务的组合面）

- **DSN 验活**：按 kb#28970 的只读探测流程，`ping` → `list_database_names` → `list_collection_names`，
  串行、不导出记录、只留 sha 指纹。**未验活前不要在报告里写「已可读库」。**
- **三方 API Key**：ALCHEMY/INFURA/QUICKNODE 属 RPC 额度类，BLAST 类 key 常与链上广播/读取挂钩；
  是否为「真 key」用一次无副作用只读调用（如 `eth_blockNumber`）判定，别做批量消耗。
- **横向串联**：仓库历史里的 `.env` 常与镜像层 `.env`（kb#28970）、本地 `.env`、CI 变量同源，
  用口令 sha256 前缀比对即可判断「是否同一套，改名/换仓不等于轮换」。
- **方法论入口**：库里另有 kb#66（公开代码托管凭据检索入口清单 + 仓库全树扫描法），
  本条补的是「私有仓 + 全 refs 全历史 + 已删除文件」这一面。

## 7. 溯源

- 本条 finding 3914（task#233，verdict=verified / status=confirmed）。
- 证据工件：`gh_scan4.py`、`gh_scan4.json`（含 DZapALM 段：5 个 hit、24 个 keypath blob、fetch 0.12MB）、
  `gh_scan4.log`（`[32/62] DZapIO/DZapALM commits=57 refs=1 paths=707 keyblobs=24 fetched=24 hits=5`）；
  本地裸克隆 `/root/artex/data/tasks/233/i140521/gh/DZapALM.git`。
- 本轮另用重写版 `gh_hist_scan.py` 对该裸克隆离线复跑，得到同样的两个 `.env` 命中与相同 blob sha。