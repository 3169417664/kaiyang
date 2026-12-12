# Yii2 白标租户：前缀可达 ≠ controller 存在（三态判据 + .php 陷阱）

## 1. 三态基线（先做，3 发，每发 ≥1.7s）
```bash
B=https://<host>; UA="$ARTEX_UA"
c(){ curl -skS --noproxy '*' --path-as-is -m 20 -A "$UA" -H 'Accept-Language: en-US,en;q=0.9' \
     -H 'sec-ch-ua: "Chromium";v="130", "Google Chrome";v="130"' -D h -o b -w '%{http_code}|%{size_download}\n' "$1"; }
c $B/                      # 典型：200|0         openresty catch-all 空体
c $B/zz-nonexist-9182.js   # 典型：404|552       openresty 原生 404（<hr><center>openresty</center>）
c $B/api/webhook           # 典型：404|1192      Yii2 ErrorHandler 渲染的 Not Found (#404)
```
判读：三态能分流 ⇒ 该前缀确实被反代到独立应用；第一发 200|0 说明前置 openresty 对未知路径也回 200 空体，"GET 路径枚举已同质化"，不要在 GET 维度继续枚举。

**证书陷阱**：白标租户的证书通常只有 ESP 自己的域名（如 SAN=*.eu.xtremepush.com），必须 `-k`，否则 curl 直接 SSL 60 失败、`%{http_code}` 为 000，会被误判成"目标不可达"。

## 2. 决定性一步：测默认 action（1 发即可定生死）
```bash
c $B/api/webhook/index      # 与 $B/api/webhook 逐字节同体 ⇒ controller 未注册
```
若 `/prefix` 与 `/prefix/index` 同体，说明 route→controller 解析失败（Yii2 抛 NotFoundHttpException），**不是**"controller 在、只是 action 名猜错"。此时再枚举 action 名（sendgrid/mailgun/bounce/notify/...）全部是同一体，属浪费预算。判据归一化：先 `sed -E 's/[0-9]{4}-[0-9]{2}-[0-9]{2} [0-9]{2}:[0-9]{2}:[0-9]{2}/TS/'` 去掉尾部时间戳行再 sha256，否则每条都不同会被误读成"响应有差异"。

## 3. 方法矩阵必做（防"路径对方法错"）
GET/POST/PUT/DELETE/OPTIONS 全部同体 ⇒ 无 405、无 Allow 头 ⇒ 不存在方法层差异；HEAD 恒 0 字节（body 被丢弃），不要拿 HEAD 的长度做判据。

## 4. 唯一可信的"应用活着"证据：内容协商分支
```bash
c_with_header "$B/api/webhook" -H 'X-Requested-With: XMLHttpRequest'
# → 404 | 37B  <pre>Not Found: Page not found.</pre>
```
HTML 模板（非 Ajax）与 `<pre>` 纯文本（Ajax）两条分支同属 Yii2 ErrorHandler ⇒ 证明请求真到了 Yii2；但两分支语义都是"路由不存在"，**不构成参数校验先于鉴权的证据**。同理 `Accept: application/json` 单独加不够（本形态下仍回 HTML），必须 `X-Requested-With`。

## 5. `.php` 后缀陷阱（解释"为什么 /prefix/index.php 反而落到前置"）
openresty 的 `location ~ \.php$` 正则优先级高于 `location /prefix/` 前缀匹配 ⇒ 带 `.php` 的请求被 php location 接走（通常直接 404 或 FastCGI 报错），**根本到不了反向代理的 Yii2**。所以 `/api/webhook/index.php` 回 openresty 552B 不代表前缀断了，而是被更高优先级 location 截胡。反之，`/api/webhook/../sdk`、`/API/WEBHOOK`（大小写）、`/webhook` 都回 openresty 200|0 ⇒ 前缀匹配同时大小写敏感、且不吃 `..` 归一化。

## 6. YII_DEBUG 判读（复用 yii2-debug 三件套，但注意阴性也值钱）
```bash
grep -l -E '/var/www|/home/|yii\\\\|#0 |Stack trace|YII_DEBUG|vendor/yiisoft' *.body
```
0 命中 + 页面结构为 `h1 Not Found (#404)` / `h2 Page not found.` / `p The above error occurred while the Web server was processing your request.` / `div.version` 仅含时间戳 ⇒ **YII_DEBUG=false**（生产正确配置）。YII_DEBUG=true 时 `div.version` 位置会换成完整栈帧与绝对路径。附带确认：路由未进 controller 时**不会下发任何 Set-Cookie**（无 Yii session），可作为"没进应用逻辑"的旁证。

## 7. CVE 前提判定（对这类面要成批判否，不要逐个实弹）
| CVE | 所需前提 | 本面是否具备 |
|---|---|---|
| CVE-2026-39850（≤2.0.54，View::renderPhpFile `_file` LFI） | 调用方数组进入 render 的 $params | ✗ 无任何 action 接收参数 |
| CVE-2024-58136 / CVE-2024-4990（Component::__set `__class` behavior 实例化） | 用户可控数组进入 behaviors 配置 | ✗ 无表单/JSON 被组件读取 |
| CVE-2025-2690 / CVE-2025-2689（反序列化 gadget） | unserialize 入口 | ✗ 无 Cookie 下发、无 body 解析、无上传 |
| CVE-2023-50708/50714（yii2-authclient state/nonce） | OAuth 登录面 | ✗ /site/login 404 |

结论口径：这不是"测不到"而是"可达面上不存在所需输入通道"，直接写 fact 证否前提，**不要构造任何 gadget 链**。

## 8. 收口判据（什么时候该停）
- 三态基线成立 + 默认 action 同体 + 方法矩阵同体 + 全子路径同体 ⇒ 应用层零凭据面穷尽，**不产出 finding**（阴性），写一条 fact 说明"前缀可达但 controller 未注册"。
- 只有出现「响应体偏离恒定 404」或「点名字段的校验错（xxx should not be empty）」或「200 且回吐配置/数据」才继续。
- 主机若 CNAME 到第三方 SaaS（Xtremepush/SendGrid/RedTrack 等）且证书不含目标域，一律定性为"第三方托管基础设施上的租户实例"，穷尽即停，不建议再投入。