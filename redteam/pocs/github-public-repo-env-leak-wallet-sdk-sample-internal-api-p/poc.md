# 公开 GitHub 仓库 wallet-sdk-sample 提交生产 .env（内部接口口令泄露）

## 0. 结论
开发商的公开示例仓库把**生产** `.env` 提交进 main 分支，零认证可读。泄露内容覆盖
白标博彩玩家后端基址、公开 api_key、**此前未公开的 `VITE_GAME_URL_API_PASSWORD`（弱默认口令）**、
WS/Chat-WS 网关与 WS_KEY、Dynamic.xyz environmentId、allowance 合约地址。
适用面：已知后端域名但被 Cloudflare/WAF 挡住时，用它补一个"内部接口口令"尝试面。

## 1. 前置条件
- 无需任何认证；仓库 public。
- 已知/可推测品牌方的 GitHub 组织或 commit author 邮箱。
- 执行机若有系统代理，raw.githubusercontent.com 直连可能被截断，必要时 `--noproxy '*'`。

## 2. 取证请求（原文可复现）
```
GET https://raw.githubusercontent.com/QubitronLabs/wallet-sdk-sample/main/.env HTTP/1.1
Host: raw.githubusercontent.com
```
响应 200，正文（**值已脱敏，复用请以 raw 实时拉取为准**）：
```
VITE_DYNAMIC_ENVIRONMENT_ID=<REDACTED-uuid>        # Dynamic.xyz 前端环境 id
VITE_API_BASE_URL=https://apiv2.<品牌域>
VITE_API_KEY=<REDACTED>
VITE_GAME_URL_API_PASSWORD=<REDACTED>              # 弱默认口令，未轮换
VITE_ALLOWANCE_ADDRESS=0x111111125421ca6dc452d289314280a0f8842a65
VITE_WS_URL=wss://wss.<品牌域>
VITE_CHAT_WS_URL=wss://chat.<品牌域>
VITE_WS_KEY=<REDACTED>
```

## 3. 判据（三条都要）
1. `curl -o /dev/null -w '%{http_code} %{size_download}'` → `200` + 百字节级，正文含 `VITE_API_BASE_URL`。
2. `GET https://api.github.com/repos/<owner>/<repo>/git/trees/main?recursive=1` 的 tree 中存在
   `{"path":".env","size":~459}` ⇒ 是被 git 正式跟踪的配置文件，不是误上传的临时产物。
3. `git --git-dir=r.git log --all -- .env`：自首次提交起存在于所有版本、无删除记录
   ⇒ 长期未轮换，凭据大概率仍有效。
   （示例仓首次提交 `bb26509`，全历史均含该文件。）

## 4. 归因（证明 .env 与目标同源）
- 仓库 owner 与目标站仓库的 commit author 为同一邮箱（示例：`qubitronlabs@gmail.com`，
  同一团队同时维护 digidice/betflux/hyperbetz 系列仓库）⇒ 该 `.env` 的 `apiv2.<品牌域>`
  就是目标生产玩家后端，而非 demo 域名。

## 5. 拿到口令之后怎么用
按成本从低到高：
1. **源站直连**：主域在 CF 后面时，先用源站 IP + `Host:` 头绕过（另见 KB
   `yescure-origin-ip-host-cf-bypass-sso-admin-gateway`），再访问 `VITE_API_BASE_URL`。
2. **游戏 URL / 内部接口**：把口令作为 query 参数、表单字段或 `Authorization` 试
   `<base>/game-url`、`/api/game`、`/internal/*`、`/api/v1/*` 这类签发/回调接口。
3. **WS 网关**：`VITE_WS_KEY` 试 `wss://...?key=` 或握手头；WS 常只做前端鉴权，权限弱。
4. `VITE_API_KEY`：试带 `X-Api-Key` / `?api_key=` 的公开接口。
5. `VITE_DYNAMIC_ENVIRONMENT_ID`：仅钱包登录前端使用，**不要当提权点**。

## 6. 常见失败原因
- 404 / 空正文：默认分支不是 `main`（换 `master`/`develop`），或 `.env` 在子目录
  （用 git trees 递归列出所有 `.env*`）。
- 200 但正文是 GitHub 404 HTML：路径拼错，raw 对不存在的文件也返回 404 页。
- 口令试接口全 401/403：① 口令仅对特定路径生效（game-url 与 wallet 分开鉴权）；
  ② 需要同时带 api_key / WS_KEY / tenant 头；③ 需要源站直连，走 CDN 会被规则拦成 403；
  ④ 确实已轮换——回仓库看是否有新提交的 `.env.example` / CI 变量。
- 别把登录页/首页 200 当认证成功，必须找到"错误口令 vs 正确口令"的响应差异。

## 7. 影响与定位
信息泄露（medium）：单凭口令未直接构成 RCE/出金，但它把"被 WAF 遮住的内部接口"
变成可认证尝试面，是后续 game-url 签发、钱包/代付链路的上游凭据来源。
