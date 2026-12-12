# 前端 Vite bundle 泄露 Drizzle ORM 完整数据库 schema（10 表全列名/类型/默认值/外键）

## 前置条件
- 目标为 Vite 构建的 SPA，前端 bundle 公开可下载（无需任何认证）。
- 服务端用 Drizzle ORM（pgTable）定义表结构，构建时表定义被整体打包进前端 bundle。

## 步骤 1：下载 bundle（判据：匿名 200 + 体积与首页引用一致）
GET /assets/index-CCaMRtZE.js HTTP/2
Host: swapnivo.org
User-Agent: Mozilla/5.0 ...

→ HTTP/2 200, content-type: application/javascript, content-length: 752057

## 步骤 2：提取 Drizzle 表定义（主判据）
# 提取 Drizzle 表定义
python3 -c "import re;s=open('bundle.js').read();[print(m.group(1)) for m in re.finditer(r'Wn\(\"([a-z_]+)\",\{',s)]"

输出 10 张表：sessions / users / admins / payment_methods / transactions / chat_messages / feedback / validation_logs / support_tickets / telegram_groups
示例 users: id,email,password,first_name,last_name,profile_image_url,is_admin,email_verified,verification_code,...
示例 transactions: id,user_id,card_type,card_value,card_number,card_pin,status,payment_method_id,payment_status,payment_amount,admin_notes,validation_status,admin_hidden,...
注：Wn 是该次构建产物里 pgTable 的混淆名，表定义体内还含列类型/默认值/外键关系（如 transactions.user_id → users.id）。

## 步骤 3：与实际接口对账（证明泄露列真实，可作拖库清单）
GET /api/transactions HTTP/2
Host: swapnivo.org
Cookie: connect.sid=<普通账号会话>

→ HTTP/2 200
[{"id":"e9f210d4-...","userId":"e807b0eb-...","cardNumber":"TEST-QA-0001","status":"pending","paymentStatus":"pending","paymentAmount":null,"validationStatus":"pending","adminHidden":false,...}]

返回字段与泄露列一一对应 ⇒ schema 泄露成立。

## 判定成立的标准
① bundle 匿名 200 可下载且体积与首页引用一致；② 正则能枚举出表名集合；③ 至少一张表的列与某个 API 实际返回字段对上。

## 失败时的常见原因
- 构建混淆名不是 Wn：不同版本/构建器 minify 结果不同 → 先在 bundle 里定位 pgTable/pg-core 特征（uuid/serial/text 默认值串、references( 调用），确定当次构建的函数名再套正则。
- bundle 文件名带 content-hash，重新部署后旧路径 404 → 从首页 HTML 重新取当前 /assets/index-*.js。
- 表定义被 tree-shaking 拆进异步 chunk → 对 /assets/*.js 全量抓取后合并提取。

## 价值/用途
- 直接得到 Postgres 库的表/列清单 = 拖库目标枚举面（10 张表全列名）。
- 后续 SQL 注入可按真实列名精准构造 payload。
- 泄露的独立 admins 表结构（含 admins.password）解释了 isAdmin 批量化无法进入 admin 面的原因：admin 与 user 鉴权分离。

## provenance
2026-11-05 ARTEX worker 意图 #7732 在本机用 curl 下载 bundle 后用 python 正则提取，未接触数据库。