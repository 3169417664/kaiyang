# SPA 壳 + 单包 JS 匿名可读：管理面蓝图与高敏字段结构全量泄露

## 一、形态
```http
GET /  HTTP/1.1
Host: <target>:8792
→ HTTP/1.1 200 OK
  Server: nginx/1.27.5
  Content-Length: 412

<!doctype html><html><head>...<title>ID.me Veterans 管理台</title></head>
<body><div id="root"></div>
<script type="module" src="/assets/index-5BkbPj7t.js"></script></body></html>
```
```http
GET /assets/index-5BkbPj7t.js  → 200 / Content-Type: application/javascript / Content-Length: 305865
sha256 949ad44c061220091ff94d6528d937bf660119d4f157db3e274ba4bcb5c50d96
```
> 412B 的壳 = 真实逻辑全在 JS。真正的攻击面不是首页，而是这个单包。

## 二、包里泄露了什么（实测 grep 结果）
| 类别 | 内容 |
|---|---|
| 令牌模型 | localStorage 键 `gpt_db_token`；`Authorization: Bearer ${token}` |
| 登录协议 | `POST /api/auth/login`，body `{username:"admin"（默认预填）, password}` |
| 接口常量 | 25 条，含 `GET /api/emails/{id}/credential`（单条邮箱凭据）、`GET /api/chatgpt-tokens`（ChatGPT token 池）、`GET /api/veterans?usage&status&age&q&page&page_size`、`GET/PUT /api/settings`（含 `ipweb_template` 代理模板）、`/api/military-pool` |
| 高敏字段名 | `ssn` / `ssn_masked` / `dob` / `full_name` / `address_line1` / `address_city` / `address_state` / `address_postal_code` |
| 其他字段 | `email` / `password` / `credential` / `refresh_token` / `access_token` / `token_exp` / `register_status` |

⇒ 字段清单本身就把这个后台的资产类型说清了：身份池（SSN + 生日 + 完整住址）、邮箱凭据、ChatGPT token 池。
前端还实现了「姓名\|dob\|ssn\|地址\|城市\|州\|邮编」的一键复制格式 —— 明确定位为身份材料批量使用场景。

## 三、阴性对照（重要：别把"蓝图泄露"误报成"数据泄露"）
```bash
for p in /api/veterans?page_size=1 /api/chatgpt-tokens /api/settings /api/emails/1/credential; do
  curl -sS --noproxy '*' -o /dev/null -w "$p  %{http_code} %{size_download}B\n" "http://<target>:8792$p"
done
# 全部 401 / 24B {"error":"unauthorized"}

curl -sS --noproxy '*' -w '\n%{http_code} %{size_download}B\n' "http://<target>:8792/api/zz_nonexist_9f3a"
# 404 / 92B
# {"message":"Route GET:/api/zz_nonexist_9f3a not found","error":"Not Found","statusCode":404}   ← Fastify 原生
```
**401 vs 404 的差分**是核心判据：说明鉴权**逐路由正确挂载**（不是统一拦截墙，也不是全站裸奔），
风险只停留在「静态蓝图公开」这一层 ⇒ 定 low，不可按"未授权读 PII"报。

## 四、复现脚本
```bash
H=http://<target>:8792
curl -sS --noproxy '*' -o idx.html -w '%{http_code} %{size_download}\n' "$H/"
JS=$(grep -oE '/assets/[^"]+\.js' idx.html | head -1)
curl -sS --noproxy '*' -o app.js -w '%{http_code} %{size_download}\n' "$H$JS"
sha256sum app.js

grep -oE '"/?(api|v1)/[A-Za-z0-9_./{}$:-]+"' app.js | tr -d '"' | sort -u        # 端点清单
grep -oE '(localStorage|sessionStorage)\.[a-zA-Z_]+|Bearer[^,;"]{0,20}' app.js    # 令牌模型
grep -oE 'username[:=]\s*"[^"]*"|password[:=]\s*"[^"]*"' app.js                    # 登录协议
grep -oE '\b(ssn|ssn_masked|dob|full_name|address_line1|address_postal_code)\b' app.js | sort -u
grep -oE '\b(credential|refresh_token|access_token|token_exp)\b' app.js | sort -u
```

## 五、常见失败原因
- 首页几 MB → 不是 SPA 壳，直接抓 `<script src>` 指向的 bundle
- `/assets/*.js` 404 → hash 变了，从 index.html 里正则取，别硬编码
- JS 有 sourcemap → 顺带试 `index-<hash>.js.map`，能拿到未压缩原始源码（价值更高）
- **业务 GET 返回 200 → 立刻升级定级**：说明鉴权真缺位，按未授权读 PII 报
- 走代理 403/被改写 → `--noproxy '*'`；Vercel/Cloudflare 前置时用 `--resolve` 钉源站
- 只 grep 到端点没有字段名 → 变量可能被压缩（`e.ssn` 变成 `e.a`）；改搜中文/英文 UI 文案（"SSN"、"Date of Birth"）再回溯字段

## 六、影响与定级
- 定 low：不含数据、不建立会话
- 实际价值（对本任务的意义）：
  1. **精准的定向验证面**：登录口是「单用户名（默认 admin）+ 单口令、无验证码/TOTP/锁定提示」→ 值得按弱凭据规则（≤50 次/入口、≤5 分钟）做有界验证
  2. **投影审计清单**：任何返回 `ssn` / `dob` / `refresh_token` 的端点都应按高危处理
  3. **认证传输位**：`Authorization: Bearer` + localStorage `gpt_db_token` → 一旦拿到 token 即可直连 25 条端点
- 若后续发现该单包还带 sourcemap 或硬编码密钥/默认口令 → 按实际情况上调

## 七、修复建议
1. 管理台静态资源加鉴权（或至少部署在非公网可达路径 / IP 白名单后）
2. 生产构建关闭 sourcemap；对 bundle 做路由与字段名的语义混淆（仅压缩不够）
3. 前端不写死 `username` 默认值；登录口加验证码/TOTP/失败锁定
4. 高敏字段（ssn/dob/credential/refresh_token）根本不应下发到前端可渲染层，改由服务端做脱敏投影