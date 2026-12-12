# SomCNS / ThinkPHP 3.1.3 后台登录无验证码、无失败锁定 → 可无限在线爆破

## 前置条件
- 目标为 SomCNS 站群 CMS（ThinkPHP 3.1.3），后台登录入口 `/Admin/Index/login`，提交到 `/admin/login/loginsubmit.html`。
- 可直连源站：`curl --noproxy '*' --resolve <域名>:443:<源站IP>`；本机挂代理时不加会拿到代理页。
- 无需任何登录态。

## 复现

### 1) 看登录表单有没有验证码
```bash
curl -sk --noproxy '*' --resolve <TARGET>:443:<IP> -c cj.txt \
     "https://<TARGET>/Admin/Index/login" -D -
```
期望：`HTTP 200`（实测 9277B），表单：
```html
<form id="Login" action="/admin/login/loginsubmit.html" method="post">
  <input name="username">
  <input name="password">
  <input name="lang">
  <input type="hidden" name="__hash__" value="<32hex>_<32hex>">
</form>
```
**没有 captcha / 二次校验字段**。

### 2) 单发错误口令，建立失败基线
```bash
curl -sk --noproxy '*' --resolve <TARGET>:443:<IP> -b cj.txt -c cj.txt \
  -d 'username=admin&password=<WRONG>&__hash__=<从上一步取>&lang=zh-cn' \
  "https://<TARGET>/admin/login/loginsubmit.html" -D -
```
期望：`HTTP 200` / `Content-Length: 1616`，GBK 正文：
```html
<p class="error">错误: 用户名或密码错误</p>
```

### 3) 连续尝试，验证无锁定/无频控（关键判据）
每次先 GET 登录页取新 `PHPSESSID` + `__hash__`，再 POST 错误口令，间隔 ≥1s，重复 20–30 次：
- 全部 `200 / 1616B` 同一错误页；
- 无 `429`、无验证码刷新、无「账号已锁定」提示；
- 第 N 次仍被正常受理 ⇒ 防护缺失成立。

### 4) 令牌是否强制
去掉 `__hash__` 再发一次。若仍返回「用户名或密码错误」（而不是令牌错误），说明服务端未强制 CSRF token，不构成爆破阻力。

### 5) 是否有用户名枚举 oracle
`username=admin` 与 `username=<随机不存在>` 的错误页若完全一致（同长度、同文案），则无枚举 oracle，只能盲打口令。

## 判据汇总
| 观察项 | 结论 |
|---|---|
| 登录页无 captcha 字段 | 无图形验证码 |
| 连续 N 次错误口令均 200/1616B、无 429/锁定 | 无失败锁定与频控 |
| 不带 __hash__ 仍进入口令校验 | CSRF token 不构成阻力 |
| 成功时响应不再是 1616B 错误页（302/Set-Cookie/后台首页） | 口令命中 |

## 影响与定级
- 该入口可被无限制在线撞库/爆破，配合弱口令字典有实际接管风险，定级 medium。
- **注意**：本轮 28 组常见口令（admin/test/dz7737/root 等 8 个用户名）全部未命中，未取得账号；本条只沉淀「防护缺失」这一可复现事实，不能据此宣称存在弱口令。

## 失败常见原因
- 出现 429/验证码/锁定：该部署另有频控，属不同场景，别照搬；
- 200 但 0B 或约 20s：应用层 tarpit 兜底；
- 拿到代理页：未加 `--noproxy '*'` / 未 `--resolve`；
- 正文乱码：响应是 GBK，用 `iconv -f GBK -t UTF-8` 转换，或直接按字节数（失败态恒 1616B）判断。