## 结论
mcp.pro-api.coingecko.com（及 mcp.api）的 execute 工具运行在独立 Deno 子进程沙箱，认证绕过只能使用生产 key 的只读配额，无法升级为凭据泄露/内网/写链。

## 实测边界
- 运行时 Deno 2.9.8，main=/app/runner.ts，cwd=/app。
- env 仅 5 项：PATH, COINGECKO_PRO_API_KEY="keyless", COINGECKO_BASE_URL="http://127.0.0.1:8788/t/<token>", DENO_NODE_SHIM_ACTIVE, DENO_DIR。
- read 权限仅 /app：/proc/*/environ、/etc/passwd、/ 均 NotCapable；/app/../proc 穿越被规范化拦截。可读 /app/server.ts、runner.ts、typecheck.ts（架构源码泄露：父进程 :8080 前门 /code-tool 持真实 key，:8788 sidecar 按 token 注入 x-cg-pro-api-key；resolveRealKey 从 x-stainless-mcp-client-envs 取 key，空/keyless 回退父进程 env）。
- write / run / ffi 全 NotCapable；Worker 可创建但权限继承。
- net 仅 127.0.0.1:8788：example.com、169.254.169.254、metadata.google.internal、stagingxyz.mcp.api.coingecko.com、127.0.0.1:8080 全部 NotCapable。
- Node 兼容层不越权：计算 specifier 动态 import("node:fs") 绕过 TS 静态检查后，读 /proc、/etc、/ 仍 NotCapable；execSync 失败；os.hostname 需 --allow-sys。
- sidecar SSRF 不可：host 强制 pro-api.coingecko.com + /api/v3 前缀，客户端授权头被删；//host、%2F%2F、../、..%2F、@host、绝对 URL、%0d%0a 全 400/404。伪 token 403。
- pro-api 只读：/key 返回配额元数据（plan/monthly_call_credit 等），/account 403，/user /me /api_key 404，无 key 明文。

## 工具面
tools/list 仅 execute、search_docs（均 readOnlyHint=true）；resources/list、prompts/list 为 -32601；scope 任意值（write/admin/...）被接受并回显但不改变工具集。/mcp 无 token/伪造 token 均 401。

## 运维注记
平台记录代理对本 host TLS EOF（curl code 35），需直连（trust_env=False / --noproxy '*'）。

## 证伪条件
若 execute 里 env 或 /proc 读到非 keyless 的真实 key、或 fetch 非 127.0.0.1:8788 成功、或 sidecar 能打到别的 host，则本结论错误。