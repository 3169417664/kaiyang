# 自研 PHP 登录接口 ?a=login 用户名枚举（e 参数差异）

## 漏洞形态
- 登录页：`GET /?a=login`（HTTP 200，含 `form_id` / `form_token` 隐藏字段与 `username` / `password` 输入框）
- 提交：`POST /?a=login`，body `form_id=<>&form_token=<>&a=do_login&follow=&follow_id=&username=<>&password=<>`
- 失败一律 `302`，`Location: ?a=login&say=invalid_login&e=<值>&username=<输入>`
- 关键差异：
  - 用户名存在 → `e=3`
  - 用户名不存在 → `e=`（空）
  - `say=invalid_login` 文案两侧相同，肉眼页面不可区分

## 前置条件
- 目标为该形态的自研 PHP 站点（登录失败以 302 Location 回传，Location 内带 `e` 参数）。
- 无需账号；实测 `form_token` 不校验（缺失、伪造、直接 GET `?a=do_login` 均照常处理），因此自动化不需要每次取 token。
- 直连源站或 CDN 边缘均可复现（本目标两者一致）。

## 复现步骤
1. `GET /?a=login`，确认页面存在 `form_id` / `form_token` / `username` / `password`。
2. 用站内已知账号（或前端/JS 里出现过的账号名）打一次基线，记录存在时的 `e` 值（本例 `e=3`）。
3. 用随机长串打一次对照，记录不存在时的 `e` 值（本例空）。
4. 批量提交候选用户名，按 `Location` 的 `e` 值二分。可完全不带有效 token：
   ```
   POST /?a=login
   Content-Type: application/x-www-form-urlencoded

   form_id=123&form_token=00000000000000000000000000000000&a=do_login&username=<candidate>&password=x
   ```
5. 解析：`curl -sS -o /dev/null -D - ... | awk -F': ' 'tolower($1)=="location"{print $2}'`

## 判据
- 同一 `say=invalid_login` 文案下，`e` 值随用户名变化且可稳定复现 → 枚举成立。
- 必须做「已知存在 + 随机不存在」双侧对照；只有单侧值不能下结论（`e=3` 也可能是"格式错误"等其它语义）。
- 用户名比较会 `trim` 尾随空格且大小写不敏感（`admin` / `ADMIN` / `"admin "` 同为 `e=3`），归一化后再统计。
- 若 `e` 恒为空或恒定，说明该参数未承载存在性语义 → 不成立，别硬套。

## 失败常见原因
- 登录页改版，字段名或 `a=do_login` 动作名变化 → 从页面表单 action/hidden input 重新取，不要写死。
- 服务端已修：失败统一文案且不再回传 `e` 参数。
- 走了本地/平台 HTTP 代理拿到代理页或被 TLS 重置 → 加 `--noproxy '*'`，必要时 `--resolve` 固定源站 IP。
- CDN 边缘缓存或 WAF 改写 302 → 对照源站直连结果。
- 频率过高触发登录限速，出现非 `e=3` / 空 的第三种值 → 降速后重测。

## 影响与关联
- 泄露账号名，为后续口令喷洒/撞库提供准确用户名清单（配合弱口令即可升级）。
- 同站点如另有找回密码接口的响应差异（如 `?a=forgot_password` 的 "No accounts found" vs "Your account was found"），属另一条独立 oracle，可交叉验证账号是否存在。
- 修复：登录失败统一 302（不携带任何区分参数），并对 `form_token` 做一次性校验；对失败请求加限速/锁定。

## 实测记录（脱敏）
- 目标：`<TARGET>`（PHP/5.6.40，LiteSpeed 源站）。
- `admin` / `ADMIN` / `admin `（尾随空格）/ `support` → `e=3`。
- `zzqwsxedcrfv` / `admi` / `supportx` / `admin123` → `e=`（空）。
- 无 token、伪造 token、直接 GET `?a=do_login` 均被同样处理并返回 `e=3`，确认 token 未校验。
- 结论：`admin`、`support` 为真实用户名；接口可无 token 自动化枚举。