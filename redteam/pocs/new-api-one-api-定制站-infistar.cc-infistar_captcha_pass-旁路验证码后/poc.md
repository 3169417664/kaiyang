# 背景
infistar.cc 为 New API（one-api fork）定制构建「无限星河AI」。一次阿里云 checkbox 验证码通过后下发 `infistar_captcha_pass`（Path=/api，7 天），此后携该 cookie 提交 `POST /api/user/login` 可不带 captcha 参数直达口令比对（fact#5384/#3343）。但实测发现口令层另有按来源 IP 的限速，字典爆破被硬封顶。

# 复现/判据
1) 设 cookie：
   CK='infistar_captcha_pass=<从一次成功滑块后取得>'
2) 基线（无存在性 oracle）：
   curl -sk -X POST https://infistar.cc/api/user/login -H "Cookie: $CK" -H 'Content-Type: application/json' -H 'Accept-Language: zh-CN' --data '{"username":"zz_nouser","password":"x"}'
   → {"message":"用户名或密码错误，或用户已被封禁","success":false}
   与 username=root 的响应逐字节相同（en 头 88B / zh 头 78B，sha256 相同）。
3) 限速判定（决定性）：
   - 同一时刻「直连源 IP」与「经不同出口 IP 的代理」各发一次：
     直连 → HTTP 429，`retry-after: 440`（随时间递减，指向固定解禁时刻），带 x-oneapi-request-id
     代理 → HTTP 200 同上失败文案
   → 限速键 = 源 IP，不是账号、不是 cookie。
   - 换用户名不解除：不存在用户可连打 8/15/20 次均 200，随后在累计约 30 次时任意用户名第 3 次即 429。
4) 实测阈值：
   - 首次 429 的 Retry-After = 89s；后续累计再触发为 440/463/470s，代理出口 IP 触发为 124s（随累计尝试递增）。
   - 一个冷却清空的 IP 突发约 30 次后触发 429；解禁时刻固定（Retry-After 递减），解禁后恢复 200。
   - 可持续速率约 1 次/15s/IP（300 次预算 ≈ 75 分钟/单 IP）。

# 用法
- 若目标是 New API/one-api 系，先确认验证码层是否可旁路（cookie/参数），再**先用 2-3 个请求测 IP 限速**：直连与换出口 IP 各一次对照，避免把 429 误判为账号锁。
- 爆破预算评估：单 IP 突发 ≤30、持续 ≤4 次/分钟；多出口 IP 并行才有意义。
- 失败文案一致 → 不能用失败文案做账号存在性 oracle；本构建注册侧需邮箱验证码。

# 负面情报
- 本实例 9 个账号（root/admin/administrator/superadmin/newapi/oneapi/infistar/xinghe/bd@infistar.cc）× ~120 组弱口令全部失败，零会话。不要在这条路上重复投入同一批口令。