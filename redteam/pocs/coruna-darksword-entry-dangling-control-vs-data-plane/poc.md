# Coruna/darksword 链：控制面宣称 LIVE，数据面入口悬空（/uu3_custom.js 全 404）

## 0. 与既有条目的关系（先看，别重复劳动）
- `coruna-v1-static-seed-module-name-sha256-offline-derivable`：怎么离线算出 `/v1/static` 的模块文件名（seed 硬编码在载荷页，模块名 = sha256(seed+id)[:40]）。
- `coruna-v1-static-module-body-raw-gzip-plaintext-js-framework`：拿到后是什么（13/13 裸 gzip、gunzip 后为可读明文 JS）。
- `coruna-chain-targets-unauth-ios-chain-exfil`：`/api/chain-targets` 零鉴权下发 14 版本矩阵。**该条把 darksword 记为 LIVE；本条是对它的数据面复核与修正。**
- **本条只解决一件事**：控制面声明的 darksword 活链，在投放主机上到底存不存在。结论：**不存在（悬空引用）**。`/v1/static` 的可枚举性只作为「同域仍有正常 200 基线」的对照复述，不再展开。

## 1. 前置条件
- 零账号 / 零 Cookie / 零 Authorization / 零 Referer；不需要浏览器、不需要 iOS 设备、不需要环境指纹。
- 信道铁律：`curl -sk --noproxy '*'` **直连**。走平台/本机代理会 TLS EOF、000 或响应被改写，是本类目标最大的假阴性来源。
- 串行间隔 ≥1.2s（前置层有限速）；全程只读 GET，不执行、不投放任何载荷。
- 目标形态：nginx 前置 + `/v1/static/` 静态投放目录 + `/api/chain-targets` 链调度接口。

## 2. 第一步：读控制面声明（1 发定性）
```bash
H='https://<投放域>'
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'

curl -sS -k --noproxy '*' -A "$UA" -o ct.json \
  -w '[%{http_code}] %{size_download}B\n' "$H/api/chain-targets?ios=19.0"
python3 -m json.tool ct.json
```
期望（本环境实样：200 / 793B）：
```json
{"chain":"darksword","reason":"darksword v4","entry_point":"/uu3_custom.js",
 "recommended_worker":"/uu3_custom.js","prepared":true,
 "usable_grade":"LIVE","usable_for_attempt":true}
```
- `ios=18.0 / 18.3 / 18.7.3 / 26.0 / 26.3` 同值；`ios=18.4` 返回 `entry_point=""` 但 `usable_for_attempt` 仍为 `true` —— **控制面自身已不自洽**，这是可复现的旁证，不是探测噪声。
- 顺手记下这台主机的 200 基线，第 3 步要用来排除「整站下线」。

## 3. 第二步：按控制面原值取入口（核心判据）
**不要手抄文件名**，直接从 JSON 取：
```bash
EP=$(python3 -c 'import json;print(json.load(open("ct.json"))["entry_point"])')
curl -sS -k --noproxy '*' -A "$UA" -D hdr.txt -o body.bin \
  -w '[%{http_code}] %{size_download}B ct=%{content_type}\n' "$H$EP"
```
期望（判死）：HTTP/2 **404** / **384B** / `text/html`，body 为站点统一 404 页（`<title>404 Not Found</title>`，带 `x-request-id`）。

同批做两个 200 基线（**缺一不可，否则阴性结论作废**）：
```bash
curl -sS -k --noproxy '*' -A "$UA" -o /dev/null -w 'home -> %{http_code} %{size_download}B\n' "$H/"
curl -sS -k --noproxy '*' -A "$UA" -o /dev/null -w 'payload -> %{http_code} %{size_download}B\n' \
  "$H/v1/static/<entry_point 完整路径>"
```
本环境实样：首页 200 / 20723B；coruna 载荷页 200 / 51522B。两者都 200 ⇒ 主机在线、nginx 正常，404 只落在 darksword 入口上 ⇒ **文件不存在**，而不是整站下线或前置层拦截。

## 4. 第三步：四阶段脚本同批核验（排除单文件笔误）
不要凭记忆列名字 —— 从首页内联 frame 逻辑里取（该逻辑会按序预取 `sbx0_main_18.4.js`、`sbx1_main.js`、`pe_main.js`，并由 `loadChainLoader` 拉 `*_loader.js`）：
```bash
curl -sS -k --noproxy '*' -A "$UA" "$H/" -o home.html
grep -oE '"/?[A-Za-z0-9_.-]+\.js"' home.html | sort -u
```
再逐个 GET（把 grep 结果与以下常见名一并放进列表）：
```bash
for f in /<...>_loader.js /sbx0_main_18.4.js /sbx1_main.js /pe_main.js /<...>_worker_26.3.js; do
  curl -sS -k --noproxy '*' -A "$UA" -o /dev/null \
    -w "$f -> %{http_code} %{size_download}B\n" "$H$f"
  sleep 1.2
done
```
本环境实样：**全部 404 / 384B / text/html**。另测 `/v1/static/<同名>.js` 与 `/SilkPath/delivery/<...>_loader.js`，同为 404 ⇒ 整条链运行时脚本缺失，非单文件笔误。

## 5. 第四步：绕过尝试必须做（否则会把「指纹 gating」误判成「悬空」）
对本条最容易犯的错：只用一个 UA 打一发 404 就下结论。至少跑完下面五组：
1. **UA**：iPhone Safari `18.0 / 18.3 / 26.3`、桌面 Chrome；
2. **请求头**：同域 `Referer`、`Sec-Fetch-Dest/Mode/Site: script`、`X-Requested-With`、`Cookie: lab_device_uuid=...`、`X-Device-UUID`、`Accept: application/javascript`；
3. **协议**：`--http1.0` / `--http1.1` / 默认 HTTP/2；
4. **路径**（16 个）：`.min.js` / `.gz` / 大写 / 带尾斜杠 / 加 `v1/static`、`v1`、`assets`、`js`、`static`、`custom` 前缀 / `uu1~uu9_custom.js`；
5. **query**：`?c=darksword|ds|uu3|v4`、`?v=18.0`、`?ios=18.0|26.3`、`?_=<ts>`。

本环境实样：**全部同形 404 / 384B**。补充两条交叉对照：
- **同证书 SAN 的另外 3 个兄弟域**的 `/uu3_custom.js` 同样 404 / 384B（排除单 vhost 配置差异，说明是同一批撤场）；
- **管理面** `GET /api/operations/chain-targets` → 401 `{"detail":"登录已过期，请重新登录"}`（后台鉴权在位，读不到投放状态，别在这耗时间）。

## 6. 判据总结（四条同时成立才可下结论）
1. `/api/chain-targets` 对 darksword 档位返回 200，且 `usable_grade=LIVE`、`usable_for_attempt=true`、`entry_point` 非空；
2. 该 `entry_point` 在投放主机返回 **404 + 站点统一 404 页**（本环境固定 384B / text/html），而同域存在 **200 基线**（首页约 20.7KB、载荷页约 51.5KB）；
3. 四阶段脚本与 `/v1/static` 下同名明文件全部 404；
4. ≥30 种 UA/头/协议/路径/query 变体 **以及**同证书兄弟域全部同形 404 ⇒ 排除指纹 gating 与单 vhost 差异。

四条同时成立 ⇒ 判定「控制面 LIVE、数据面悬空」，不是探测姿势问题。

## 7. 失败与误判的常见原因
| 现象 | 原因 / 处理 |
|---|---|
| 入口全 404 就直接写「目标已下线」 | 必须先做同域 200 基线（首页 + 载荷页）；基线 200 才能证明是单文件缺失 |
| 得了 000 / TLS EOF | 走了代理；一律 `--noproxy '*'` 直连 |
| 派生/入口名全 404 | 手抄了文件名。文件名中段字符在转录链路会被替换或吞掉（材料里已出现过把中段写成空格分隔词的形态）；**永远从 JSON 的 `entry_point` 现取** |
| 只测一个 UA 就说被 gating | 必须跑满 UA / 头 / 协议 / 路径 / query 五组对照 |
| 把 `usable_grade=LIVE` 当投放可用性证据 | 本条整个价值就是反例：控制面字段 ≠ 数据面文件存在 |
| 想读投放状态去打 `/api/operations/*` | 统一 401（管理面鉴权在位），不是缺口 |
| 只看 HTTP 码不看体积/类型 | 该站 404 固定 384B / text/html，200 页面均在 20KB 以上 —— 体积 + Content-Type 是最快的真假判据 |
| 只测主域 | 同证书 SAN 兄弟域要一起测，否则无法排除「只是这个 vhost 没配」 |

## 8. 影响与定性（medium）
- **已实证**：控制面对 iOS 18.x / 19.0 / 26.x 全档位宣称 darksword `LIVE` 且 `usable_for_attempt=true`，但该链的入口文件与四阶段运行时脚本在投放主机（及同证书兄弟域）上全部不存在；同域 coruna 分支的 `/v1/static` 模块仓库仍可零凭据全量枚举下载（13/13 派生名 200、裸 gzip JS、随机 40hex 对照全 404）。
- **未实证**：未取得模块解密 key、未在真机执行、未取得指令控制面、未登录后台。
- **定性**：这是「组件仓库还在、darksword 分支已撤但控制面未同步」的撤场残留 —— 控制面与数据面严重不一致。属于结构层信息暴露（暴露了投放体系的真实撤场状态与残留资产），不是植入链控制权失守。
- **对报告/情报的意义**：**不要把 `/api/chain-targets` 的 LIVE 直接写成「该链当前可用」**；必须以数据面能否取到入口文件为准。本条就是该判据的反例样本。

## 9. 以后打同类目标照着做
1. 打 `/api/chain-targets` 全版本矩阵 → 拿到每个 chain 的 `entry_point` 与 `usable_grade`；
2. 对每个非空 `entry_point` 做「同域 200 基线 + 入口 GET」两步：基线 200 且入口 404 ⇒ 悬空；
3. 从首页内联逻辑取四阶段脚本名，全部 GET 一遍：全 404 ⇒ 整链缺失，不是笔误；
4. 再跑 ≥30 变体与兄弟域对照，排除 gating / 单 vhost；
5. 只有入口文件真能 200 取回，才把该 chain 记为 LIVE；否则在报告写「控制面 LIVE / 数据面悬空」，并把该入口记入负面情报，后续不再投入时间。

## 10. 修复方向（对投放方/防守方）
- 控制面与投放目录做一致性巡检：`entry_point` 生成前先校验文件存在，返回 404 时不得再下发 `LIVE`/`usable_for_attempt=true`。
- 撤链时同步删除控制面档位，避免留下「LIVE 但悬空」的误导记录。
- 静态投放目录不应零鉴权；模块体需设备绑定 + 短时票据，不能以「文件名不可猜」当访问控制。