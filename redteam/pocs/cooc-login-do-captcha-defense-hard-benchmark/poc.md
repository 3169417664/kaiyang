# login.do 验证码防护面实测（判据库）

## 前置条件
- 直连源站 `103.41.0.227:443`，Host 头 `coocapi.shurongdai.cn`（绕域名级 WAF；requests 需 `trust_env=False` 或 curl `--noproxy '*'`）
- 协议（cooc.js 还原）：
  - `unionId` = AES-CBC(key=`0f6wM64BryXkXElwz7aXukmO`, iv=`hermes_user_data`) 的 hex
  - `password` = SHA256(明文).hexdigest() **前 32 位**（不是 64 位全串）
  - 其余字段：appId=12&osType=1&deviceId=1

## 请求模板
```
POST /channelManager/user/login.do
Content-Type: application/x-www-form-urlencoded

unionId=<AES hex>&password=<sha256[:32]>&graphicId=<签发的UUID>&graphicVerificationCode=<猜测>&appId=12&osType=1&deviceId=1
```

## 判据（实测结论）
1. **验证码字段强制且严格校验，无 fail-open**：
   - 缺 graphicVerificationCode / graphicId 或空串 → `20008 缺少必要参数`
   - 空 code+有效 id、空 id+有效 code、graphicId=全零 UUID（未签发）、跨验证码 id（cap1 的 id 配 cap2 请求）→ `20028 图形代码验证失败`
   - 错误固定值 0000/1111/0/00000000/aaaa/AAAA → 全部 20028
   ⇒ 无空值/固定值/任意 id 逻辑绕过。放弃走逻辑绕过路线。
2. **验证码错误提交零频控零锁定**：同一 graphicId 10 线程 15 rps 提交 2000+ 次全部正常返回业务 JSON 20028，无 429/封禁。锁定只统计“验证码正确+密码错误”的路径（见配套条目 5次/30min），验证码层可放心高频试错。
3. 验证码形态：95x36 PNG，约 5-6 位大小写字母+数字混合。
4. tesseract OCR 对该验证码准确率不足；两轮 ASCII 位图人工判读+组合暴力（64+2159+~530 次）未命中，且过期 id 与错误 code 同回 20028 无法区分。**结论：用 ddddocr（见配套全自动条目），别走 tesseract/人工判读。**

## 证伪条件
若 login.do 缺验证码字段时返回“密码错误”而非 20008/20028，则“验证码强制”结论不成立——实测未出现。

## 失败常见原因
- password 传了 64 位全串 → 永远密码错误（协议是 slice(0,32)）
- 未直连源站/走了代理 → 域名级 WAF 拦 .do 接口
- graphicId 未先调签发接口获取（构造的 UUID 不会被接受，20028）