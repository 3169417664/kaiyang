# Epay 新版 SPA 后台登录：字段名判据（跨实例通用坑）

## 结论
`POST /admin/auth/login`（易支付新版 SPA）只接受 **`username` / `password`**（+ `enc`）。
传 `user` / `pass` 会被判为「未提供用户名」，在**参数校验阶段直接早退**，返回
`200 / 51B {"code":400,"msg":"用户名或密码不能为空"}`。

## 为什么这是条能毁掉一整轮的坑
该端点的执行顺序是：
```
路由 → [锁检查] → 字段非空校验 → ... → 口令比对
```
`username/password` 齐全时，**锁检查在字段校验之前**，所以锁生效时会直接吐锁文案；
而 `user/pass` 形态压根递不出 username，永远落在 51B 参数校验分支。

于是两类误判同时发生：
1. **假阳性**：拿 51B 当「非锁文案」⇒ 误判「锁已解除」⇒ 白白消耗口令额度。
2. **假阴性**：随后 40 发全部落在同一个 51B 上 ⇒ 被记成「40 组口令全错」，
   实际是**一次口令比对都没做过**。

同理，历史把「空 body → 用户名或密码不能为空」当作「零成本锁态探针」也是错的：
空 body 与 `user/pass` 走同一条早退分支，**探不到锁态**。零成本锁态探针只能是
`{"username":<随机>,"password":<随机>,"enc":0}`——它不消耗口令尝试（锁生效时直接拒），
但能真实反映锁态。

## 现场复现（pay.clygen.com，2026-11-13T09:18Z）
| 请求体 | 状态 | 体积 | 正文 |
|---|---|---|---|
| `{"username":"zzv1_x","password":"Zz9!v1_x","enc":0}` | 200 | 117B | `多次登录失败，暂时禁止登录。可删除 runtime\/admin_login.lock 文件解除限制` |
| `{"user":"zzv2_x","pass":"Zz9!v2_x","enc":0}` | 200 | 51B | `用户名或密码不能为空` |
| 空 body | 200 | 51B | 同上 |
| form-urlencoded + `username/password` | 200 | 117B | 锁文案 |
| `PUT` 同路径 | 200 | 2020B | 自定义「404 - 页面不存在」（动词未注册） |

两种键名的 md5：117B 档 `f330d544cd3117b48b14b5070c75cc32`，51B 档 `436ef52107aed3f8d04bb6807586b0d5`。

## 旁证：锁本身是全局文件锁，非会话 / 非 IP
- 零 Cookie 全新进程首发即命中锁文案 ⇒ 换 PHPSESSID 不复位（第四次独立否定
  kb#28400 §7.3 的「丢 Cookie 即复位」结论）。
- 路由归一化全灭：`/admin/auth/login/` 尾斜杠、`/Admin/auth/login` 大小写、
  `//admin/auth/login` 双斜杠 —— 均 200/117B 同 md5，锁检查在路由入口无条件前置。
- `enc=1` + sysinfo 公钥 RSA(pkcs1v15) 密文 ⇒ 同样 117B 锁文案，加密分支不分流。
- `username` / `password` 传数组 ⇒ 仍 117B（锁检查前置于类型校验）。
- 锁文件不可从 Web 触碰：`GET /runtime/admin_login.lock` 与 `GET /runtime/` 均
  `403 / 548B` nginx 默认页（md5 相同）⇒ runtime 整目录 deny，无自助解锁路径。

## 同代际的两个零鉴权白名单端点（不构成绕过）
- `GET /admin/auth/getPublicKey` → 200 / 515B PEM 公钥（与 `/user/auth/sysinfo` 的
  `public_key` 同源）。注意 **POST 同路径是 404/2020B，只有 GET 注册**。
- `GET /admin/auth/checkLogin` → 200 / 46B `{"code":200,"msg":"","data":{"isLogin":false}}`
  （会话状态 oracle，零凭据只回 false）。
- 阴性对照：`POST getPublicKey`、`POST checkLogin`、`GET logout`、
  `POST /admin/common/getMenuList` 全 404/2020B ⇒ 仅两条白名单，不是整段控制器漏挂。

## 跨实例警告
同族但**键名相反**的实例存在：fe.i6ls.com 的 `/user/auth/login` 提交契约是
`user/pass/enc/remember`（`username` 只是前端表单模型名，见 fact 136544）。
⇒ **不要跨实例套用键名**，每个实例都要先做「两键名双口径基线」这 2 发。