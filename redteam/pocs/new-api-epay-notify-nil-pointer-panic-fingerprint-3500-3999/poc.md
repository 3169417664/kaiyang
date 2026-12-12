# New API 兄弟实例 /api/user/epay/notify 匿名 panic 指纹（:3500/:3999）

> 与知识库 id=136「New API 支付回调/初始化免鉴权面判定清单」互补：id=136 讲 epay/notify 的**验签三段拦截**（三步任一失败回同一句 4B `fail`），本条记录的是同一路由在**部分实例上会先触发 nil pointer panic**，gin Recovery 把 panic 信封原样回吐给客户端，构成比 `fail` 更强的实例指纹。

## 前置条件

- 能直连源站 IP（Cloudflare 前置时必须 `curl --noproxy '*'` 或 requests `trust_env=False` 绕过平台/本地代理，否则拿到的是边缘页，结论全错）。
- 无需任何凭据、无需任何查询参数或请求体：GET 裸打即可（该路由在 router 里 GET/POST 都注册，见 id=136 源码段）。
- UA 带浏览器形（Chrome/131 之类），避免被基础指纹规则拦。

## 复现命令

```bash
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'
# 候选兄弟实例端口逐个打（本例 3500 / 3999，主站 3000 做对照）
for p in 3500 3999 3000; do
  echo "---- port $p ----"
  curl -sS -m 12 --noproxy '*' -A "$UA" -D - -o /tmp/b.$p \
    "http://<源站IP>:$p/api/user/epay/notify" \
    | grep -i -E '^HTTP|content-length|x-oneapi-request-id'
  echo "[body] $(head -c 240 /tmp/b.$p)"
  sleep 2
done
```

## 判据

| 实例形态 | 响应 | 含义 |
|---|---|---|
| 缺陷实例（:3500/:3999 实测） | `200` + `Content-Length: 206`，body 为 `fail{"error":{"message":"Panic detected, error: runtime error: invalid memory address or nil pointer dereference. Please submit a issue here: https://github.com/Calcium-Ion/new-api","type":"new_api_panic"}}`，带 `X-Oneapi-Request-Id` 头 | 匿名无参请求即触发后端 nil pointer dereference；panic 信封由 gin Recovery 中间件原样回吐 → 确认组件为 Calcium-Ion/new-api 系，且该实例存在「epay client 未初始化即取用」一类配置/代码差异 |
| 正常实例（:3000 主站实测） | `200` + `Content-Length: 4`，body 仅 `fail`，无 panic 信封 | 同一路由只回验签失败短句（id=136 的三段拦截行为）——证明 panic 不是同栈共有，而是兄弟实例的独立缺陷 |

- 同一 IP 多端口部署时，两个端口同现 panic 信封可排除单实例偶发（实测 :3500 与 :3999 两发响应逐字节同构，仅 Request-Id 不同）。
- `type: "new_api_panic"` 与上游仓库 URL 是直接指纹，不用再抓 /api/status 猜版本线。

## 利用价值

1. **实例指纹**：一条请求同时锁定「New API 系」+「该实例 epay 链路初始化异常」，比 header/页面指纹更硬。
2. **兄弟实例差异定位**：主站正常、兄弟实例 panic，说明部署了不同代码/配置分支——兄弟实例往往是更旧的 fork 或未收口的调试部署，攻击面优先级高于主站。
3. panic 本身（206B 信封）只泄漏类型与仓库，不含堆栈路径/参数，**不构成 RCE/读文件**，勿夸大定级（本条 low）。

## 失败时的常见原因

- 走了代理没 `--noproxy '*'`：打到 CF 边缘或出口代理页，拿不到源站直连回显。
- 打成 `/api/epay/notify`（404）：真实路径是 `/api/user/epay/notify`（userRoute 前缀）。
- 带了查询参数/请求体：带参数会走到验签分支，反而回 4B `fail` 掩盖 panic——**必须裸打**。
- 端口不是部署了缺陷分支的实例：同路径回 4B `fail` 即该实例无此缺陷（这也是有效的对照结论）。

## 附：登录时延侧信道（未复核，勿当结论用）

2026-11-08 的原始 intent 曾实测 `POST /api/user/login`（统一 61B 错误文案）对存在用户（root）比不存在用户名多耗 ~50ms（210ms vs 257-263ms，2+2 交替），源码判据为 `model/user.go ValidateAndFill()` 仅对存在用户执行 bcrypt(cost10) 比对。但 2026-11-09 复核 4 发（nonexistent 218/204ms，root 196/195ms）**未复现分离**（方向反转，疑网络抖动/负载所致）。若要采用必须：同口径（直连、同 UA、间隔≥1.5s、2+2 交替）复测且差分方向稳定无重叠，否则按原证伪条件作废。另注意 CriticalRateLimit 登录侧 ~20 次/20min 共享配额，多次复测会烧光额度。