# BEpusdt 管理后台弱口令不可测：secureRoute 会话门 + 随机 10 位入口/账号/密码

## 结论（打到 BEpusdt 后台时先读这条，省一轮预算）
对 BEpusdt（main 分支 / v03413 系）做后台弱口令验证在**原理上走不通**，不是口令强度问题：
1. `POST /api/auth/login` 虽以 `checkAuth=false` 注册，但 `sessionAuth()` 对 secureRoute 内**全部**路由先检查 session 里的 `admin_secure=true`，缺失直接 `403 {"code":403,"msg":"unauthorized access"}`（40B）并 Abort —— 请求**到不了** ShouldBindJSON 与 bcrypt 比对。
2. 进门的唯一钥匙是访问安装时随机生成的隐藏路径 `model.GetC(model.AdminSecure)`，由 `noRoute()` 把会话标志置 true。
3. `ConfInit()` / `bepusdt reset` 生成的三要素均为随机：`AdminSecure = "/" + hash[0:10]`、`AdminUsername = hash[10:20]`、`AdminPassword = hash[20:30]`（bcrypt 存储）。**不存在默认账号/默认密码/默认后台入口**。

## 三态判真伪（30 秒定论）
```bash
H='https://bepusdt.<domain>'
curl -sk --noproxy '*' -o /dev/null -w '%{http_code}:%{size_download}\n' "$H/api/auth/zz9q7x"   # 404:18 「404 page not found」
for d in '' '{"username":"admin"}' '{"username":"admin","password":"123456"}'; do
  curl -sk --noproxy '*' -X POST -H 'Content-Type: application/json' -d "$d" \
    -w '\n%{http_code}:%{size_download}\n' "$H/api/auth/login"
done
# 三发全为 403:40 {"code":403,"msg":"unauthorized access"} 且 md5 相同 ⇒ 被门拦，未进绑定层
```
- 三发字节级一致 = 请求未到达 JSON 绑定/bcrypt ⇒ **弱口令维度不可测**，直接停手。
- 若三发出现差异（400 字段校验错 / 401 口令错），说明该实例门已被打开或有定制，才值得继续。
- 门内/门外对照：`POST /api/order/list`、`/api/conf/gets`、`/api/wallet/list`、`/api/dashboard/home`、`GET /api/auth/info` → 全 403/40B 同 md5；直接 `engine.Group` 注册的 `/api/v1/pay/methods`、`/api/v1/pay/notify`、`/submit.php` 可达。

## 正确入口方向（别再打 login）
- 门外匿名 handler：`POST /api/v1/pay/methods`（空体 500 + Gin 绑定错误原文）、`POST /api/v1/pay/notify`（空体 200「fail」）、`GET/POST /submit.php`（易支付兼容，实测提示「商户号【PID】必须固定为1000」）。
- 碰 `/api/v1/pay/info`、`/pay/checkout/{id}` 前先各投 1 发：**裁掉收银台族的实例会 404/18B**（实测某部署即如此），不要照搬 IDOR 打法。
- 静态面：`/secure/assets/`、`/payment/assets/` 可能开目录列举（200/1289B），但子目录通常 404/0B。

## 指纹
响应头恒带 `payment-gateway: https://github.com/v03413/BEpusdt`（含 404 路径）；`server: cloudflare` 说明前置 CF，不影响应用层判定。

## 证据来源
2026-11-11，ARTEX 执行机，curl 8.x 全程 `--noproxy '*'`：https://bepusdt.bei-bei.shop 三态 403/40B md5=34b4d086 vs 对照 404/18B md5=53af239e；8 组默认弱口令全部同 md5 403/40B，无 Set-Cookie、无 429；源码核对 BEpusdt main（app/router/router.go、app/handler/auth/auth.go、app/model/conf.go、app/cmd/reset.go）。