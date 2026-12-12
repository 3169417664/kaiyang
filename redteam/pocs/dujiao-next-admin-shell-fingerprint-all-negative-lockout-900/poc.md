# Dujiao-Next 纯后台部署：指纹 + 全阴收口判据

## 一、这是什么
Dujiao-Next 是与独角数卡（dujiaoka/Dcat）同源生态但**重构版**的发卡站后端：Go 后端 + Vue3 后台 SPA，管理 API 统一挂 `/api/v1/admin/*`，响应为 `{"status_code":...}` 风格 JSON。它可能被部署成：
- 完整商城（前台商品页 + 顾客下单/查单）
- **纯后台壳**（只挂 admin SPA 与 /api/v1 管理面，前台不存在）

本条目记录第二种形态的识别方法（实测目标即此形态），用于**快速判断能不能打到取码面/资金面**，以及登录口的失败锁定边界。

## 二、前置条件
- 出网可直连；代理环境一律 `--noproxy '*'`（避免代理改写导致 403/证书异常误判）。
- 用浏览器 UA 更稳：`-A 'Mozilla/5.0 ... Chrome/131'`。

## 三、第一步：指纹确认（是否 Dujiao-Next）
```bash
H=https://TARGET
curl -sk --noproxy '*' --max-time 25 "$H/" -o root.html -w '%{http_code} %{size_download}\n'
grep -o '<title>[^<]*</title>' root.html
grep -oE '/assets/index-[A-Za-z0-9_-]+\.js' root.html | head
# 反向信息头
curl -skI --noproxy '*' "$H/" | grep -iE 'server|x-powered-by'
```
判据（纯后台壳）：
- 200，体积很小（约 600~700B），`<title>Dujiao-Next Admin</title>`，引用 `/assets/index-<hash>.js`。
- 响应头 `Server: Tengine`（另有 `Server: target155.example.com` 这类上游署名）。
- `http://TARGET/`（明文 HTTP）常被前置 nginx 直接 404——**说明只挂了 https vhost**，别因此误判站点不存在。

## 四、第二步：抓 JS bundle 提端点，判断有无前台/查单面
```bash
curl -sk --noproxy '*' "$H/assets/index-<hash>.js" -o app.js; wc -c app.js
grep -oE '/api/v1/[A-Za-z0-9_/{}.-]+' app.js | sort -u > eps.txt
grep -E 'admin/' eps.txt | head -50
grep -iE 'order-search|search-order-by-email|detail-order-sn|/buy/|/create-order' eps.txt
```
判据：
- 端点**全部**是 `/api/v1/admin/*`（card-secrets import/export/generate/template、gift-cards generate/export、orders、payments、authz RBAC、2fa、procurement、affiliates、compliance 等 60+）。
- **不存在**任何顾客侧路由 → 无前台下单链、无查单链。此时 KB#588 独角数卡三接口（`/order-search` → `/search-order-by-email` → `/detail-order-sn`）在本部署上**根本不存在**，不要去撞。

## 五、第三步：匿名面鉴权口径（判断是不是真鉴权齐备）
```bash
for p in /api/v1/orders /api/v1/admin/card-secrets/stats /api/v1/admin/2fa/status /api/v1/admin/authz/me /api/v1/admin/compliance/status; do
 echo "== $p"; curl -sk --noproxy '*' "$H$p"; echo
 curl -sk --noproxy '*' -H 'Authorization: Bearer x' "$H$p"; echo
done
# 对照：独角数卡经典路径应 404
for p in /goods /categories /shop /user/member /order-search /buy/1; do echo -n "$p "; curl -sk --noproxy '*' -o /dev/null -w '%{http_code}\n' "$H$p"; done
```
判据：
- 无 token → HTTP 200 但 body `{"status_code":401,"msg":"缺少 Authorization header"}`。
- `Bearer x` → `{"status_code":401,"msg":"无效的 token"}`。
- 经典前台路径全 404。
→ 双口径 401 = 鉴权中间件齐备，无匿名回显/IDOR。

## 六、第四步：登录口与失败锁定（决定能否爆破）
```bash
curl -sk --noproxy '*' -H 'Content-Type: application/json' \
 -d '{"username":"admin","password":"admin"}' "$H/api/v1/admin/login"; echo
```
判据：
- 错误口令 → HTTP 200 + `{"status_code":401,"msg":"用户名或密码错误"}`（注意是 body 里带 401，HTTP 层仍 200，别只看状态码）。
- **第 5 次失败起** → `{"status_code":429,"msg":"登录尝试过多，请在 900 秒后重试"}`，即按账号 900s（15min）锁定。
- 实测字典：admin/admin、admin/admin888、admin/admin123、admin/123456、admin/admin888888 —— 全 401。

## 七、收口结论与止损
纯后台壳 + 管理面全部双口径 401 + 登录口 5 次/900s 锁定 ⇒ 该站只到**信息暴露级**（暴露了后台存在与完整 API 地图），无可达取码面/资金下发面。到这一步应停止在该站继续投入（不要反复撞查单、不要无节制爆破），把精力转向有前台商城/查单面的姊妹站。

## 八、失败/误判常见原因
- `http://` 404 就断定"站点不存在"——错，只挂了 https；一定要试 https 并看 `Server:` 头。
- 用 `curl -f` 或只看 HTTP 状态码判 401——本产品鉴权失败是 HTTP 200 + body 内 `status_code`，要用 `grep status_code` 判。
- 走代理导致 SNI/证书/源站改写异常 → 假 403/假 404；一律 `--noproxy '*'` 复测。
- 把"Dujiao-Next"误当"Dcat Admin 独角数卡"去套 `/admin/auth/login`、`/admin/carmis`——路径体系完全不同（本产品是 `/api/v1/admin/login` + JSON body）。
