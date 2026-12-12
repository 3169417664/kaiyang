#!/usr/bin/env bash
# ============================================================
# 邮件发件人伪造可行性核查（SPF/DMARC/DKIM 配置判据）
# 示例目标：koipaymentnow.com（支付/金融类品牌，冒名发信价值高）
# 前置：无需任何账号，公网 DNS 可达即可；本机装 dig（bind-utils / dnsutils）
# 原理：SPF/DMARC 是接收方 deciding 是否拒收冒名邮件的依据；
#       SPF 以 ~all 结尾 + DMARC p=none => 接收方不会因认证失败而拒收，
#       攻击者可伪造任意 @<TARGET> 发件人投递钓鱼/收款指令邮件。
# ============================================================

TARGET=koipaymentnow.com
# 权威 NS（先 dig NS $TARGET 拿到），再用公共解析器 8.8.8.8 做双源校验
AUTH_NS=pixel.dns-parking.com

# ---- 1) SPF：末位限定符是判据核心 ----
#   ~all = SoftFail（仅建议标记，不拒收）        => 可伪造
#   -all = HardFail（SPF fail 时接收方倾向拒绝） => 此路不通
#   ?all / +all / 无 TXT 记录                    => 基本无防护
dig +short @${AUTH_NS} ${TARGET} TXT
# 实测回显: "v=spf1 include:_spf.mail.hostinger.com ~all"

# ---- 2) DMARC：策略强度是判据核心 ----
#   p=none                        => 不隔离不拒绝，照常投递 => 可伪造
#   p=quarantine / p=reject       => 有强制处置，此路不通
#   另看有无 rua=/ruf=：没有则域名方也无报告可发现冒用
dig +short @${AUTH_NS} _dmarc.${TARGET} TXT
# 实测回显: "v=DMARC1; p=none"

# ---- 3) MX 与 DKIM 选择器（辅助判断邮件栈与验签覆盖面）----
dig +short @${AUTH_NS} ${TARGET} MX
# 实测回显: "5 mx1.hostinger.com." / "10 mx2.hostinger.com."
# 对已知选择器逐一查；空密钥 "v=DKIM1;p=" 表示该选择器未启用
dig +short @8.8.8.8 hostingermail-a._domainkey.${TARGET} TXT
dig +short @8.8.8.8 hostingermail-b._domainkey.${TARGET} TXT
dig +short @8.8.8.8 hostingermail-c._domainkey.${TARGET} TXT
# 实测回显: 仅 hostingermail-a 有公钥；b、c 均为 "v=DKIM1;p="（空密钥）

# ---- 4) 双源校验 ----
# 权威 NS 与公共解析器各查一遍，关键记录回显一致才算坐实，
# 排除缓存污染/仅解析器视角的差异。

# 判据汇总（成立 => 判「发件人可伪造，medium」）：
#   SPF 末位 ~all/?all/+all  且  DMARC p=none（缺 rua/ruf 更佳）
# 失败/不成立时的常见原因：
#   - SPF 为 -all 且 DMARC p=quarantine|reject  => 接收方会处置，不可伪造
#   - DMARC 有 sp= 子策略对子域名另设策略，需单独查子域
#   - 仅查了公共解析器缓存（旧记录），未对权威 NS 复核
# 落地限制（常见坑）：
#   - 本机/办公网 25/587 出站常被运营商过滤，验证投递需自建 VPS MTA；
#     配置判据本身用 dig 即可坐实，不必真发信
#   - 部分收件方（Gmail/Outlook）会对无 DKIM 签名的信额外降权，
#     p=none 保证的是「不因认证失败被拒收」，不保证进收件箱