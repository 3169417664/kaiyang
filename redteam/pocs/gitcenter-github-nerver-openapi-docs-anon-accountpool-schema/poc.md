# GitCenter（GitHub 账户集群管理系统）文档面零鉴权泄露 · 复现记录

## 0. 资产与指纹
- 入口：https://github.nerver.cc （源站 141.147.154.215:443，Caddy → FastAPI/uvicorn，HTTP/2）
- 产品自述（来自 openapi.json info 段，原文）：
  {"openapi":"3.1.0","info":{"title":"GitCenter Web API",
   "description":"GitHub 账户集群管理系统 · REST + WebSocket","version":"1.0.0"},"paths":{"/api/v1/health":{...}}}
- 规模：paths 58 条，components.schemas 86 个，components.securitySchemes = {}（空）

## 1. 主请求（一发定论）
curl -sk --noproxy '*' -o openapi.json \
     -w '%{http_code} %{size_download} %{content_type}\n' \
     https://github.nerver.cc/openapi.json
# => 200 91025 application/json

GET /openapi.json HTTP/1.1
Host: github.nerver.cc

HTTP/2 200
content-type: application/json
content-length: 91025

# 交互式文档同样匿名可用
curl -sk --noproxy '*' -o /dev/null -w '%{http_code} %{size_download}\n' https://github.nerver.cc/docs    # 200 1016
curl -sk --noproxy '*' -o /dev/null -w '%{http_code}\n'                          https://github.nerver.cc/redoc   # 200

## 2. 阳性对照（证明数据面有守卫，本泄漏面为「契约非数据」）
GET /api/v1/accounts?limit=1 HTTP/1.1
Host: github.nerver.cc

HTTP/2 401
{"error":"unauthorized","message":"Admin login required; POST /api/v1/auth/login first","detail":null}

# 21 条业务路径 + 2 条随机不存在路径（含 /api/v1/zznonexist_baseline_ab12cd）
# 全部 401 / 102B 同一文案 → 该 401 无路由存在性区分能力。
# 另两条匿名可读的良性面（仅供状态确认，不改结论）：
#   GET /api/v1/auth/status => 200 {"admin_enabled":true,"api_key_required":false,"authenticated":false,"username":null}
#   GET /api/v1/health      => 200 {"ok":true,"initialized":true,"ws_connections":0}

## 3. 契约中泄露的内部实现细节（离线 grep openapi.json 原文摘录）

### 3.1 账号池凭据字段（components.schemas.Account）
email / email_password / username / gh_password_current / totp_secret_current /
gh_id / country_iso / register_ip
=> 库内同时持有 GitHub 口令、邮箱口令与 TOTP 种子；账号池/邮箱池/2FA 三面可直接按字段名构造验证。

### 3.2 TOTP 生成端点描述
「返回该账号的当前 TOTP 6 位码与本周期剩余秒数……密钥永远不出网」
=> 服务端持 TOTP secret 并代为出码（Get Account Totp）。

### 3.3 admin 口令存储形态
change-password 描述原文：「写 sha256(new) → config.admin.password_hash」
=> 单轮、无盐的 sha256 存储，属可离线做强度验证的面（本条未做离线破解，不声称可破）。

### 3.4 config 深合并的实现级风险（文档自述）
「POST 时把整个 admin:{}、ipweb:{user_id:""} 顶级 dict 提交上来 → 浅合并直接替换
 → 用户 IPWEB 凭据 / admin 密码 hash 一夜之间全没了」
+「关键字段（admin.password_hash / paths.db）额外保护」
=> 写面 POST /api/v1/config 的语义与「保护字段」白名单由文档自行交底。

### 3.5 数据库类型（原文残缺，结论待定）
accounts/ids-by-filter 描述里，报错示例为「400 bad_query …DSL 编译失败…500 db_error <串词> 异常」，
其中库类型那一小段在材料里即为残缺/串词形态，不可辨。**不要据此处猜具体库引擎**；
若要定 DB 类型，需另有配置面或报错面直接证据。

### 3.6 第三方代理凭据视图
ProxyConfigResponse = 「当前 config.ipweb.* 视图」，含 user_id / password /
gates{americas/emea/apac}，默认 gate1/2/3.ipweb.cc:7778
=> IPWEB 住宅代理凭据的三个网关出口全部列明。

### 3.7 危险写面（契约全列明请求体 schema，均为 POST）
POST /api/v1/config                                   （深合并，见 3.4）
POST /api/v1/workflows/register                       （GitHub 账号 register 全流程）
POST /api/v1/workflows/rotate_2fa                     （2FA 轮换）
POST /api/v1/workflows/extract_token_and_export       （PAT 抽取导出）
POST /api/v1/workflows/change_password                （改 GitHub 密码）
POST /api/v1/workflows/password_reset                 （GitHub /password_reset
                                                       + DataDome captcha + IMAP 抓 TOKEN 三步全流程）
=> 从「盲扫猜接口」变成「按 schema 精确投递」。

## 4. 判据总结（同类目标照抄）
1) /openapi.json 匿名 200 + application/json + 能解析出 paths/components → 契约泄露成立；
2) 契约文本里能读出凭据字段名 / 口令存储形态 / 第三方凭据视图 → 泄露有实际危害（本条已确认 5 项，DB 类型待定）；
3) 数据面抽样应 401（有守卫）→ 结论只写「契约与内部实现细节泄露」，不得写成「账号数据被读取」；
4) securitySchemes 为空只是文档没声明，不能据此推断「无鉴权」——以数据面实测为准。

## 5. 失败排查
- 走平台 mitm 代理：content-length 被改写或 TLS 中断 → 必须 curl --noproxy '*' 直连源站。
- /docs 404 不代表关闭：Starlette 可单独关 UI，但 /openapi.json 常残留在位，二者分别探。
- 本目标对随机不存在路径也回 401，不要用 401/404 差异做路由 oracle，路由清单只从 openapi.json 取。
- 只测域名的 443：同族常另有明文高位端口（本任务其他条目即如此），需先做端口面枚举。

## 6. 复现产物
openapi.json（91025B）可逐字节复现；本记录不含任何账号数据、口令或 TOTP 值。