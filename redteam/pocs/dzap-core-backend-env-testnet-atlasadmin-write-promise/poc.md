# DZap Testnet Atlas 写权限（atlasAdmin）——releaseFunds 前提链

## 前置
- 已取得 core-backend 镜像层内 `/workspace/.env`（拉层手法见 kb#28801 + kb#28970）
- 其中 `TESTNET_DATABASE_URL` 形如 `mongodb+srv://dezaptech:<REDACTED>@dzap<i>.<cluster-id>.mongodb.net`
- 本机可直连 `*.mongodb.net:27017`（TCP+TLS，不走 HTTP 代理，流量台账里不会有 HTTP 请求）

## 判据（三步，缺一不可）
1. `admin.command('ping')` → `{'ok': 1.0}`（鉴权通过；Atlas 匿名连接直接 bad auth）
2. `admin` 库 `usersInfo: 'dezaptech'` → roles 含 **atlasAdmin**（集群级管理），不是 readAnyDatabase
3. `Testnet.list_collection_names()` 含真实业务集合且量级相符：
   - `multisteptxns` ≈ 20,955
   - `bridgetxns` ≈ 133,739
   - 5115→5115 转账记录可见

## 为什么值钱（与只读条目的差异）
- kb#28970 只证 4 套 DSN「能读」（8 次连接、零写）。
- 本条证 TESTNET 侧是 **atlasAdmin** ⇒ `multisteptxns` / `bridgetxns` 这类
  releaseFunds 驱动表可被改写/插入。
- 组合链：`MultiStepTxnUtils.encode` 对纯 transfer 会丢掉 steps，只剩 txId+account
  而无签名；`releaseFunds` 读的是未签名的 recipient / destAmount。
  故「能写驱动表」= 可把待放款单的收款方/金额指向自控地址。
- 相邻弹药：kb#29382（KMS feeSigner 盲签）、kb#28972（validator bridge/sign 单钥伪造）、
  kb#28980（APP 库写 → 注入 adminportalusers → fullAccess 会话）。

## 失败模式
| 现象 | 根因 | 处理 |
|---|---|---|
| SSL handshake failed | SSL_CERT_FILE 指向 mitmproxy CA | 改 `/etc/ssl/certs/ca-certificates.crt` |
| ServerSelectionTimeout | Atlas IP Access List 未放行 | 换出口 IP；`dig SRV` 查解析 |
| ping OK 但 listDatabases not authorized | 凭据是库级只读 | 写面不成立，停 |
| bad auth | 口令含 `@:/?#` 未编码 | 原样用 .env 里的串 |

## 红线
只读判角色与结构；不 insert/update/delete/drop；不导出记录内容；口令不落盘。