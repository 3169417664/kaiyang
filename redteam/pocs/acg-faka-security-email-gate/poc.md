## 结论
`POST /user/api/security/email` 是**写方法但只写会话本人**，且被三重门锁死；不存在「无 UserSession」「写入目标取请求体 uid/id」两条可利用前提。按阴性收口。

## 拦截器
类级（无方法级覆盖）：
```php
#[Interceptor([Waf::class, UserSession::class], Interceptor::TYPE_API)]
class Security extends User
```
- UserSession 两个分支（字节不同，判读别混）：
  - `63B`「当前页面会话失效，请刷新网页..」= Referer host ≠ 本站 host
  - `57B`「登录会话过期，请重新登录..」= USER_SESSION cookie 缺失 / UserSessionManager::authenticate 返回空

## 写入目标
```php
$user = $this->getUser();   // Context::get(User::SESSION)，即 UserSession 注入的当前会话用户
...
$user->email = $_POST['email'];
$user->save();
```
请求体 `uid`/`user_id`/`id` 一律不读，完全不参与定目标。

## 门序（3.8.6）
1. `stepThrottle((int)$user->id)` → 键 `secstep:uid:{uid}`，10 次 / 300 秒；超限「验证过于频繁，请稍后再试」
2. `Str::verifyPassword($user->password, $user->salt, $_POST['password'], unsafePost('password'))`
   - bcrypt 前缀走 `password_verify`；`$storedHash === ''` 直接 false
   - 失败「登录密码不正确」
3. `Throttle::clear($throttleKey)`
4. `$this->email->checkCaptcha($_POST['email'], Email::CAPTCHA_BIND_NEW /*0x3*/, (int)$_POST['email_captcha'])`
   - Bind\Email 查 session 键 `BIND_NEW_EMAIL_{email}`（Consts\Email::CAPTCHA_BIND_NEW）
   - 无键 / `code != code`（松散比较）/ `time + 300 < time()` 均 false
   - 失败「邮箱验证码不正确」
   - 发码侧 `sendCaptcha` 用 `mt_rand(100000, 999999)` 写入同一 session 键（60s 冷却），无法离线预测
5. 仅 3.8.6：`AccountResolver::taken($_POST['email'], (int)$user->id)` → 按 email/phone/username 三列查他人占用；命中「该邮箱已被他人绑定」
6. `$user->save()` + `UserLog::write($user, 'email', '修改了绑定邮箱')` → `json(200, "修改成功")`（43B）

## 版本差异（3.8.5 → 3.8.6）
整文件 diff 仅 4 处：`email()` / `phone()` 各新增 `AccountResolver::taken` 唯一性检查；`emailBindNew()` / `phoneBindNew()` 的唯一性判断由裸 `User::query()->where` 换成 `AccountResolver::taken`。其余逐字节相同。
两版 `email()` 都**没有** `Validation::email()` 格式校验——但密码 + 验证码门在前，空/畸形邮箱到不了落库。

## 返回字段
仅 `code` / `msg` / `data=[]`，不回显本人或他人邮箱、不含绑定态。「该邮箱已被他人绑定」是唯一可判别他人占用的文案，但必须先过密码与验证码两门。

## 判据档（已校准）
| 字节数 | 文案 | 含义 |
|---|---|---|
| 43B | 修改成功 | 真实写入分支 |
| 46B | 该邮箱已被他人绑定 | 唯一性门（3.8.6） |
| 52B | 验证码发送成功 | emailBindNew 发码成功 |
| 57B | 登录会话过期，请重新登录.. | UserSession kick() |
| 63B | 当前页面会话失效，请刷新网页.. | UserSession Referer 不符 |
| 548B | （nginx 页） | 边缘/WAF 层 |

## 复用口径
同类实例该 action 无需投包即可阴性收口：源码若仍是上述结构（`$user = $this->getUser()` + `verifyPassword` + `checkCaptcha(BIND_NEW)`），改他人邮箱不成立、无会话也进不去。只有出现「写入目标取请求体 uid」或方法级拦截器被摘掉时才值得实测。