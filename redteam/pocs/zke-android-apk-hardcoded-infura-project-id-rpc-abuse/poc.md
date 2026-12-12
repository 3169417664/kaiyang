# zke 官方 Android APK 硬编码 Infura project id（第三方 RPC 额度盗用）

## 归类
`info-leak` · low。属于「客户端制品硬编码第三方服务凭据」家族；判据核心是
**静态提取 → 线上验活 → 假 id 阴性对照** 三段式（同一模板可套 WalletConnect projectId、
Alchemy key、Firebase web apiKey、Sentry DSN 等）。
同族参考：`前端-bundle-硬编码-walletconnect-reown-项目级-projectid-打-rpc.wal`（id 4662，前端 bundle 版）。

## 前置条件
- 目标官方 APK 可匿名下载（无需账号）。
- 本地有 `unzip` / `strings`；Flutter 包建议用 blutter（生成 `pp.txt` = Dart 字符串池）。
- 验证只用 Infura 的**只读** JSON-RPC 方法；不得发交易或做压力测试。

## 复现步骤

### 0) 取包、定身份
```bash
curl -sSLO '<APK_URL>'                     # 官方 CDN / 下载页直链
unzip -l <apk> | head -20
python3 - <<'PY'
from androguard.core.apk import APK
a = APK('<apk>')
print(a.get_package(), a.get_androidversion_name(), a.get_androidversion_code())
PY
# 本例：com.fmine.zkeApp / 6.7.6 / 6030039，文件名 zke_6.7.6_6030039.apk
```

### 1) 静态提取（Flutter AOT）
```bash
# blutter 输出目录里的 pp.txt 是 libapp.so 的 Dart 字符串池（常量串全在里面）
blutter <apk_dir>

grep -aoE 'https?://[^"[:space:]]*infura[^"[:space:]]*' pp.txt | sort -u
# → https://mainnet.infura.io/v3/<32hex PROJECT_ID>
```
非 Flutter 包的做法：
```bash
unzip -o -q <apk> -d apk_x
grep -aE 'infura\.io/v3' -r apk_x | head
# 或 jadx / mobsf 全量搜 'infura'
```

### 2) 验活（最小只读调用）
```bash
curl -sS --noproxy '*' -X POST 'https://mainnet.infura.io/v3/<PROJECT_ID>' \
  -H 'Content-Type: application/json' \
  -d '{"jsonrpc":"2.0","method":"eth_chainId","params":[],"id":1}'
```
期望：
```json
{"jsonrpc":"2.0","id":1,"result":"0x1"}
```

### 3) 阴性对照（必做）
```bash
curl -sS --noproxy '*' -X POST 'https://mainnet.infura.io/v3/0000000000000000000000000000dead' \
  -H 'Content-Type: application/json' \
  -d '{"jsonrpc":"2.0","method":"eth_chainId","params":[],"id":1}'
```
期望：
```json
{"error":{"code":-32602,"message":"invalid project id: 0000000000000000000000000000dead"}}
```
真 id 返回 `result`、假 id 返回 `invalid project id` —— 两条同时成立才判定 id 真实有效，
否则只是「格式看起来像 key」的假阳性。

## 判据汇总
1. APK 内明文出现完整 `mainnet.infura.io/v3/<32hex>`（不是只有域名模板）；
2. 该 id 的 `eth_chainId` 返回 `0x1`；
3. 随机/全 0 的假 id 被 `-32602 invalid project id` 拒绝。

## 影响与边界
- 任何人拿到公开 APK 即可用这个 id 打 Infura，消耗项目 credit / 触发限流；
  极端情况让 App 自身链上查询不可用，或给运营方带来计费。
- 不触达用户数据、钱包、资金 → low。
- 边界：**只做只读验证**。不做 `eth_sendRawTransaction`、不做批量压测（那会实实在在打掉对方配额）。

## 失败常见原因
| 现象 | 原因 |
|---|---|
| pp.txt 里没有明文串 | APK 已加固/字符串加密，或 blutter 没 dump 成功（改用 jadx、或从历史版本/旧 CDN 取未加固包） |
| 只搜到 `infura.io` 域名 | id 在运行时拼接（分段常量），需看字符串邻接或直接搜 32hex 片段 |
| 请求返回代理页/超时 | 本机有系统代理/TUN，必须 `--noproxy '*'` 直连 |
| 真 id 也返回 invalid project id | id 已轮换/被吊销，或复制时少了字符；以阴性对照确认格式无误后判为已失效 |