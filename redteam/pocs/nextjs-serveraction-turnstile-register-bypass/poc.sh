#!/bin/bash
# 前置：目标 API 侧注册已关（POST /auth/customer/emailpass/register → 403 {"message":"Registration is closed."}）
# 但 storefront(BFF) 的 Next.js Server Action 注册动作未同步该策略 → 可继续造真实 customer

# ===== 1. 现场重取 action 元数据（勿套历史串）=====
curl -sk --http1.1 -x http://127.0.0.1:17890 https://aiprimego.com/register -o reg.html
grep -oE 'name="\$ACTION_KEY" value="[^"]+"' reg.html
grep -oE '[0-9a-f]{40,42}' reg.html | sort -u
grep -oE 'name="[A-Za-z$_][^"]{0,40}"' reg.html | sort -u   # email/password/first_name/last_name/locale/cf-turnstile-response

# ===== 2. 取真 Turnstile 票：不要找 sitekey 字符串 =====
# 实测 sitekey 在 HTML / 线上 page chunk(237B loader) / 本地 chunk 全部 0 命中，
# DOM 也没有 [data-sitekey] 容器；但 window.turnstile 就绪且 api.js 以 render=explicit 加载。
# 唯一可行形态 = 轮询隐藏域被填值：
#   await page.goto('https://aiprimego.com/register')
#   for (60x1s) token = await page.evaluate(()=>document.querySelector('[name=cf-turnstile-response]')?.value)
# 实测 60s 内必出 794 字符票（1.AR0LnnOUukw-...）

# ===== 3. 投递：字段名必须带 _1_ 前缀（这是历史手工 multipart 全失败的原因）=====
curl -sk --http1.1 -x http://127.0.0.1:17890 \
  -F '_1_$ACTION_REF_1=' \
  -F '_1_$ACTION_1:0={"id":"<现场重取的40位action id>","bound":"$@1"}' \
  -F '_1_$ACTION_1:1=[{"status":"idle"}]' \
  -F '_1_$ACTION_KEY=<现场重取的ACTION_KEY>' \
  -F '_1_email=zz<rand>@example.com' -F '_1_password=<强口令>' \
  -F '_1_first_name=ZZProbe' -F '_1_last_name=Probe' -F '_1_locale=en' \
  -F '_1_cf-turnstile-response=<794字符真票>' \
  https://aiprimego.com/register -D reg.hdr
# 判据（写死）：303 + Set-Cookie _apg_jwt=<512字符HS256> = 成功造出 customer
#   无票 / 假票 XXXX.DUMMY.TOKEN.XXXX → 一律 500 / 2138B "500: Internal Server Error" / 零 Set-Cookie
#   真假分叉清晰 ⇒ 票确实被 siteverify 校验，不是注册无门

# ===== 4. 自证 + 长期复用 =====
# 解 JWT payload：actor_id=cus_xxx, actor_type=customer, app_metadata.customer_id=cus_xxx
curl -sk --http1.1 -x http://127.0.0.1:17890 -H "Cookie: _apg_jwt=<jwt>" https://aiprimego.com/api/me
#   → 200 {"customer":{"first_name":"ZZProbe","email":"zz<rand>@example.com"}}
#   （对照：无 cookie 恒 200/17B {"customer":null}）
# 后续无需再跑浏览器：口令登录在 /auth 面未被关
curl -sk --http1.1 -x http://127.0.0.1:17890 -X POST -H 'Content-Type: application/json' \
  --data '{"email":"zz<rand>@example.com","password":"<强口令>"}' \
  https://api.aiprimego.com/auth/customer/emailpass    # → 200 524B {"token":"eyJ..."}