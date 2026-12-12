# 复现脚本思路（/opt/artex/data/sessions/conv-2408/probe_oracle.py）
# 1) 从 APK assets 取 api_public.pem / api_private.pem
# 2) AES-128-CBC 内层 JSON: {"grant_type":"password","username":<phone>,"password":sha256(pw).hexdigest()[:20]}
# 3) encrypt_p = RSA_PKCS1v1.5(quote(K+I)), body=base64(AES(K, IV=I, JSON)), headers:
#    encrypt_version:1.0, encrypt_router:AnMjSjfe87, Authorization: Basic YXBwOjEyMzQ1Ng==
# 4) POST http://kcfsaodaso.apskajelc.com/AnMjSjfe87/oauth/token
# 判据：108B 且解密含「用户已被锁定」→ 该手机号已注册且锁定；88B「用户名或密码错误」→ 无分叉
# 结论：仅信息泄露。锁定账号在 token 端点被前置拦截，不校验口令、不签发 token；无解锁/绕过路径。
# 限流：约 5 req/8s 触发 429「访问频率超限，请稍后再试」，单发间隔建议 >=25s。