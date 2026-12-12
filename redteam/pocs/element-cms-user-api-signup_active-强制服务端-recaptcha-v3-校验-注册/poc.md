# Element CMS 注册面（signup_active）阴性验证

## 结论
`POST /user/api/signup_active`（JSON）是现行唯一可用的注册 handler，服务端强制校验 reCAPTCHA V3，不是只在客户端渲染 checkbox。
- 无 token / `__reCaptchaTokenV3: ""` → `200 67B {"status":"fail","error":"Please complete the captcha to proceed."}`
- 任意非空 `__reCaptchaTokenV3`（伪造串、数组 `["x"]`）→ `200 45B {"status":"fail","error":"reCaptchaV3Failed"}`
- `__reCaptchaTokenV2` / `g-recaptcha-response` 填假值不被采信，仍回 67B
- 注入 `captcha_verified` / `skip_captcha` / `recaptcha_verified` / `captcha` 键无效
- 每次尝试后 `POST /user/api/signin_state {"email":...}` 恒 `{"status":"success","data":{"state":"not_exists"}}` → 未建号

## 契约（来自匿名可读 /dist/js/money_user.js.map 与 /recaptcha/client.js）
- apiRoot `/user/api/`，所有 handler 为 POST + `Content-Type: application/json`
- signup_active body：`{email,password,first_name,last_name,signup_source:"",referer:"<当前URL去hash>",__reCaptchaTokenV3}`（V2 流程用 `__reCaptchaTokenV2`）
- 成功后前端跳 `/subscribe/check_your_email/` —— 设计上注册后仍需邮件激活
- `/user/api/signup` 在 bundle 中无调用点（死代码），实测 POST → `302 location: https://money.com:443/_404/`
- staging/qa 的 `/user/api/signup_active` → `301 https://money.com/user/api/signup_active`（无独立实现）

## 复现
```
curl -sS --noproxy '*' --resolve money.com:443:13.33.67.115 \
 -H 'Content-Type: application/json' -H 'Accept: application/json' \
 --data '{"email":"zz-<rand>@example.com","password":"Zz!Pass1x","first_name":"Zz","last_name":"P","signup_source":"","__reCaptchaTokenV3":"zzfake"}' \
 https://money.com/user/api/signup_active
# → {"status":"fail","error":"reCaptchaV3Failed"}
curl -sS --noproxy '*' --resolve money.com:443:13.33.67.115 -H 'Content-Type: application/json' \
 --data '{"email":"zz-<rand>@example.com"}' https://money.com/user/api/signin_state
# → {"status":"success","data":{"state":"not_exists"}}
```

## 负面边界/别再走
- 不要再用挑战站免 captcha 手法外推到主站注册（#18585 的 secure.money.com/challenge/homebuyer/sign-up 已 301→vault/404）
- 不要试图用 `__reCaptchaTokenV2`/`g-recaptcha-response` 替代 V3
- 唯一绕过需真实 V3 token（浏览器执行 grecaptcha.execute），且成功即建号并触发激活邮件，属高风险副作用
- 想验证「staff 邮箱能否拿 pm」应走 signin / signin_with_google（另有条目），不是注册
