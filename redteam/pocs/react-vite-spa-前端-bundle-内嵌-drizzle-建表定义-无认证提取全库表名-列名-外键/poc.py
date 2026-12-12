# 打法：React/Vite SPA 内嵌 Drizzle 表定义提取

适用条件：前端 bundle（/assets/index-*.js）由 Vite 打包，服务端用 Drizzle ORM（常与 express + Postgres 组合，Replit 部署尤常见）。开发时 schema 文件被误打进客户端 chunk。

判据：bundle 内出现 `primaryKey().default(gen_random_uuid())` / `.notNull()` / `unique()` 链式调用，表定义形如 `Xxx("users",{id:le("id").primaryKey(),...})`（压缩后表定义注册函数名不定，本靶为 `Wn`）。

提取方法（python）：
```python
import re
s = open('bundle.js', encoding='utf-8', errors='replace').read()
# 1) 找表定义注册函数名：形如 Wn("users",{...});
tables = re.findall(r'(\w+)\("(\w+)",\{', s)
# 2) 对每张表切出完整定义体（大括号配平），读列名 le("col") / t_("col") / zt("col") 及 .references(...)
for m in re.finditer(r'(\w+)\("(\w+)",\{', s):
    start = m.end() - 1
    depth, i = 0, start
    while i < len(s):
        if s[i] == '{': depth += 1
        elif s[i] == '}':
            depth -= 1
            if depth == 0: break
        i += 1
    print(m.group(2), '=>', s[start:i+1])
```

产出：全部表名、列名、类型、默认值、外键关系（可直接作为 SQL 注入按列构造与越权面枚举的弹药）。

实测产出（swapnivo.org，2026-11-05）：10 张表 users/admins/sessions/payment_methods/transactions/chat_messages/feedback/validation_logs/support_tickets/telegram_groups 全列名，含 users.password、users.password_reset_token、admins.password（独立管理员表，/api/admin/signin 不走 users 表）、sessions.sess（connect-pg-simple Postgres session store）。

坑与负面结论：
1. 此类 bundle（纯 React 渲染）通常【没有】存储 XSS 面：dangerouslySetInnerHTML 一般只出现在 React 内部实现与 Radix UI 静态 CSS 注入（判据：`__html:` 上下文是 `[data-radix-*-viewport]{...}` 常量），用户文本全走 children 转义。审计 752KB 压缩 bundle 用 `__html\s*:` 定位业务相关点即可快速收口。
2. schema 泄露 ≠ 可拖库：express+Drizzle 全参数化，泄露的列名只能服务注入/越权测试的构造，不直接给数据。
3. 若 sessions 表在 Postgres（connect-pg-simple），伪造管理员会话需要真实 sid + 签名 secret，bundle 里没有 secret 就死路。
4. admin 面与用户面常同 bundle：grep `/api/admin/` 可直接还原管理端点清单与管理员登录邮箱占位符。