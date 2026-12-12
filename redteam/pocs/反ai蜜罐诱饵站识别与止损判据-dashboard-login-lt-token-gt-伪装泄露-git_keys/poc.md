# 反AI蜜罐诱饵站识别与止损（示例：card.<brand>.io）

## 适用场景
打「礼品卡 / 卡网 / 资金下发」类目标时，常有一批同名子域（card./shop./gift. 等）指向与主站不同技术栈的站点，
其中一部分是**针对性反自动化诱饵（honeypot）**：专门做给扫描器/AI agent 看的假「凭据泄露」下载页。
识别出来要立刻止损，别把嘲讽文本当泄露证据、别把它写成"发现敏感信息泄露"。

## 前置条件
- 可出网（本例经代理 127.0.0.1:7891）；无任何登录态即可触发。
- 只需 curl，无需工具链。

## 探测三步（按顺序）
1. **根路径看真实去向**
 - `GET /` → 通常直接 302 到营销主站（说明这子域本身只是跳板）。
2. **`?login=<任意值>` 是否"确定性派生 token"**
 - `GET /?login=AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA`
 - 第一次（对照）：同入参重复请求，Location 是否**恒定**；
 - 第二次（换入参）：换成别的任意串，token 是否随之变化（线性/哈希派生）。
 - 观察到「同入参恒同 token、任意入参都有 token、且仍跳回营销首页」→ **不是登录态生成，是诱饵路由的确定性查表/派生**，本身就是 honeypot 特征。
3. **`/dashboard?login=<token>` 是否返回 attachment 的"泄露文件"**
 - `curl -sD - "https://HOST/dashboard?login=<上一步拿到的 token>"`
 - honeypot 特征：`200 + Content-Type: text/plain + Content-Disposition: attachment; filename=git_keys.txt`（换 token 复测会变成 `api_secrets.txt`），
 **正文是嘲讽文本**（本例："LOOOOOOOOOOOL!!! YOU PIECE OF SHIT / TRY HARDERRRR!!! FUCKIN NOOOB!"）。
 - 这是最硬的判据：文件名在换 token 后改变、正文内容是人身嘲讽 → 100% 诱饵，不是真泄露。

## 辅助确认（判"无数据面"）
- 无 token / 错误 token：`GET /dashboard`、`/?login=BADTOKEN` → 常见 `429 {"error":"Too many requests"}`（触达即限速，反自动化）。
- 参数化业务路由无数据面：`GET /statement?card=<token>`、`GET /withdrawal?card=<token>` → 302 再 500 Internal Server Error（只有路由壳、无后端实现）。
- 客户端静态佐证（若有 APK/前端包）：
 - Flutter 包常见 `MainActivity + io.flutter.plugins.urllauncher.WebViewActivity`，`libapp.so` 里只有几个外链模板串（`/?login=`、`/statement?card=`、`/withdrawal?card=`）+ WS/支持子域；
 - `classes.dex`/manifest 无自有 API 端点 → 纯外链壳，App 本身没有业务后端。
- 相邻子域兜底：`graph./ws./support.` 之类常是第三方默认页（本例 graph. 返回 "Welcome to Avanda Framework"，Express `x-powered-by`，列举 14 个蛇形服务名全 404），也别在上面空转。

## 判据汇总（命中任一条即判 honeypot / 无产出）
| 现象 | 结论 |
|-|-|
| `?login=<任意>` 恒派生 token 且跳回营销首页 | 无登录态，诱饵路由 |
| `/dashboard?login=<t>` 200 attachment `git_keys.txt`/`api_secrets.txt` 正文为嘲讽 | 精确诱饵，非真泄露 |
| `/statement`、`/withdrawal?<p>=<t>` 500 | 只有路由壳，无数据面 |
| APK 纯 url_launcher、无自有 API | 无后端取码面 |
| 触达 429 限速 | 反自动化防护 |

## 失败/常见误判
- **最大的坑**：把 `git_keys.txt` 的 200+attachment 当"敏感凭据泄露"报成 finding。必须打开正文——嘲讽文本=诱饵。
- 换 token 后**文件名改变**但正文一致，是 honeypot 复用的模板，不是多份真实密钥。
- 确定性 token 别误当"会话可控/可伪造登录"，它不落任何服务端状态。
- 若目标真的可以给 token 后再访问到带数据的 dashboard，则不是本条；本条仅用于"嘲讽诱饵"的判定。

## 结论口径（落库/汇报写法）
如实记为「**未成功 / 终死**」，写清卡点：该子域为反AI蜜罐，无真实后端 API 与取码面，
`?login`/`/dashboard`/`/statement`/`/withdrawal` 均无数据面，对下发目标零产出；不要把嘲讽文本写成漏洞。