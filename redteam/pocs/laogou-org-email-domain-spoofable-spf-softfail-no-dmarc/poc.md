# 邮件域可被外部伪造（SPF softfail + 无 DMARC/监控模式 + 无 DKIM）

## 判定逻辑（为什么算漏洞）
- 主域 SPF 以 `~all`（softfail）收尾：域外伪造发信只被"标记不强制"，多数收件方默认策略下仅进垃圾箱甚至收件箱。
- 主域 `_dmarc` 为 NXDOMAIN：完全无 DMARC 策略 → 无强制对齐、无拒收/隔离、站长无滥用报告通道（被伪造也收不到证据）。
- 实际发件子域（注册验证码发件地址所在域）DMARC 为 `p=none`：即使 SPF(-all) 全 fail 也不强制处置，仅监控。
- 两域常见 DKIM selector 全部 NXDOMAIN → 对齐只剩 SPF 单通道且无强制。
- 业务为发卡/电商类、全程依赖邮件触达用户（注册验证码、订单通知），用户对 @该域邮件天然信任 → 钓鱼可信度高，伪造 admin@/support@/noreply@ 或仿真验证码样式邮件在多数默认网关策略下可送达。

## 实测验证（2026-11-13，平台测试机直发，强化原判定）
- 通道：python3 smtplib 直连收件测试邮箱域 MX（in.mail.tm:25，EHLO 中性域 → STARTTLS）；伪造 envelope-from（admin@laogou.org / noreply@mail.laogou.org）MAIL FROM 全部 250 接受，无前置拦截。
- 结果：3 封伪造 From 测试邮件（admin@laogou.org ×2 标准形态、noreply@mail.laogou.org ×1）全部进入 mail.tm 测试邮箱收件箱（API /messages 可见）；SPF hardfail 样本（mail.laogou.org 为 -all + DMARC p=none）同样未被拒收/隔离。
- 收件方行为：mail.tm 后端为 Haraka（Received: by in.mail.tm (Haraka/3.1.x)），不插入 Authentication-Results/X-Spam 头；from 字段如实呈现伪造地址+显示名，无"外部发件人"警示标记；与真实官方邮件（同 noreply@mail.laogou.org 发件人）在呈现上无可区分痕迹。
- 注意：Haraka 实例存在 DATA 阶段 450 "Failed to store message" 但实际入库的响应怪癖，判读以 API 收件箱为准。
- 边界：只证明"默认策略收件方（mail.tm/Haraka）"入收件箱；Gmail/企业网关等 DMARC 强制方未测，不可外推。

## 复现步骤（每步含判据）
1. 主域 SPF —— 证明 softfail 非强制：
```
nslookup -type=TXT laogou.org
```
判据：存在 `v=spf1 ... ~all`（softfail）。若为 `-all` 则本条不成立。

2. 主域 DMARC —— 证明无策略：
```
nslookup -type=TXT _dmarc.laogou.org
```
判据：`NXDOMAIN`。若返回 `p=reject` 或 `p=quarantine` 则本条不成立。

3. 发件子域 DMARC —— 证明监控模式：
```
nslookup -type=TXT _dmarc.mail.laogou.org
```
判据：`v=DMARC1;p=none;...`。p=none 即不强制。

4. 发件子域 SPF：
```
nslookup -type=TXT mail.laogou.org
```
判据：`v=spf1 include:spf1.dm.aliyun.com -all`（阿里云企业邮，严格但 DMARC p=none 兜底）。

5. 实弹验证（受控，只发自建测试邮箱）：
```
python3 smtplib 直连 <收件域MX>:25，EHLO 中性域 → STARTTLS
MAIL FROM:<admin@laogou.org>  → 预期 250（无前置拦截）
RCPT TO:<自建测试邮箱>
DATA: From: 显示名 <admin@laogou.org>（formataddr 正确形态），正文无害测试文本
```
判据：收件箱出现该邮件、from 呈现为伪造身份、无警示标记即坐实。

## 修复判据（证伪条件）
- `_dmarc.laogou.org` 出现 `p=quarantine`/`p=reject`；
- 主域 SPF 收尾改 `-all`；
- 发件子域 DMARC 升级为强制策略并启用 DKIM 签名对齐。
任一满足，本结论需重新评估。

## 失败/误判常见原因
- **查错 MX**：SMTP 路由按【收件域】的 MX 走，不是 mail.tm 平台域名自身的 MX（mail.tm 的 MX 是 mx.yandex.net，会对测试域用户 550 No such user）。
- 递归 DNS 缓存导致 NXDOMAIN 假象：换 resolver 复核。
- DKIM "未发现"≠"不存在"：selector 可任意命名。
- From 头含非 ASCII 显示名时必须用 formataddr+Header 只编码显示名，否则整头被 RFC2047 编码导致收件方解析不出地址（呈现异常会降低仿真度）。