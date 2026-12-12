#!/usr/bin/env bash
# ============================================================
# BTCC 邮件发件人可伪造性核查（SPF 多条/permerror + DMARC p=none + OTP 子域无 DKIM）
# 背景：otp.btcc.com 是真实的注册/登录验证码发件域（noreply@otp.btcc.com），
#       该域认证配置失效 => 任意第三方可伪造官方 OTP 邮件做钓鱼。
# 前置：公网 DNS 可达 + dig(dnsutils) + openssl；无需账号、不接触目标、不发信。
# 判据全部来自 DNS TXT，公共解析器与权威 NS 双源一致才算坐实。
# ============================================================

MAIN=btcc.com
OTPDOM=otp.btcc.com
PUB=8.8.8.8
# 先 dig NS $OTPDOM 拿权威 NS：本例 ns-934.awsdns-52.net
AUTH=ns-934.awsdns-52.net

echo "===== 1) SPF：条数与末位限定符 ====="
# ~all = SoftFail（不拒收）；-all = HardFail（此路不通）
# 关键：同一域名发布 >1 条 v=spf1 = 违反 RFC 7208 §3.2，接收方返回 permerror
#       => SPF 校验整体失效（比 ~all 更彻底）
for d in $MAIN $OTPDOM; do
  echo "--- $d (public $PUB) ---"
  dig +short TXT "$d" @$PUB | grep -i 'v=spf1'
  echo -n "[$d] SPF 条数 = "
  dig +short TXT "$d" @$PUB | grep -ci 'v=spf1'
  echo "--- $d (authority $AUTH) ---"
  dig +short TXT "$d" @$AUTH | grep -i 'v=spf1'
done
# 实测 btcc.com  : 1 条 "v=spf1 include:amazonses.com include:mail.zendesk.com include:_spf.google.com ~all"
# 实测 otp.btcc.com: 3 条
#   "v=spf1 include:amazonses.com include:qcloudmail.com ~all"
#   "v=spf1 include:amazonses.com ~all"
#   "v=spf1 include:spf.onesignal.email include:mailgun.org ~all"
#   => 条数=3 => permerror => SPF 判据直接成立

echo "===== 2) DMARC：策略强度 + 子域策略 sp= ====="
# p=none 且无 sp= => 组织域与子域都不隔离不拒收
for d in $MAIN $OTPDOM; do
  echo "--- _dmarc.$d ---"
  dig +short TXT "_dmarc.$d" @$PUB
  dig +short TXT "_dmarc.$d" @$AUTH
done
# 实测 btcc.com     : "v=DMARC1; p=none; adkim=r; aspf=r; rua=mailto:support@btcc.com,mailto:rua@dmarc.brevo.com"
# 实测 otp.btcc.com : "v=DMARC1; p=none;"
# 注意 adkim=r / aspf=r = relaxed 对齐，比 s 更宽松，也利于伪造信通过

echo "===== 3) DKIM：OTP 发件域是否存在可对齐签名 ====="
# OTP 域无任何 selector 记录 => 伪造邮件不存在可对齐的 DKIM 签名
for s in default google mailjet s1 s2 s1024 selector1 selector2 k1 mail smtp ses amazonses \
         mailgun onesignal qcloud qcloudmail dkim edm sendgrid; do
  r=$(dig +short TXT "${s}._domainkey.${OTPDOM}" @$PUB)
  [ -n "$r" ] && echo "[+] ${s}._domainkey.${OTPDOM} = $r"
done
# 实测：全部 NODATA（OTP 域无 DKIM）

# 主域仅有的两个 selector 还是 1024-bit，强度不足
for s in google mailjet; do
  echo "--- ${s}._domainkey.$MAIN ---"
  dig +short TXT "${s}._domainkey.$MAIN" @$PUB | sed 's/.*p=//' | base64 -d 2>/dev/null \
    | openssl rsa -pubin -inform DER -text -noout 2>/dev/null | head -3
done
# 实测：Public-Key: (1024 bit)（两个都是 1024-bit）

echo "===== 4) 对照（证明 p=reject 可行，p=none 是自身策略缺失）====="
dig +short TXT _dmarc.google.com @$PUB
# 实测："v=DMARC1; p=reject; rua=mailto:mailauth-reports@google.com"

echo "===== 判据汇总 ====="
cat <<'EOF'
成立（可伪造发件人，medium）：
  A. 目标发件域 SPF 记录条数 >1 => permerror（或单条且末位 ~all/?all/+all）
  B. 该发件域（或组织域回退）DMARC = p=none 且无 sp= 强制策略
  C. 该发件域无可对齐 DKIM selector（全 NODATA 或 1024-bit）
  D. From 地址是真实在用的官方发件人（历史真实邮件 fromfull / 官网 noreply@ 确认）
不成立/失败常见原因：
  - 任一域存在 p=quarantine/p=reject（注意组织域回退：子域无 _dmarc 时继承主域）
  - SPF 只有单条且以 -all 结尾
  - 只查公共解析器缓存（旧 TXT），未对权威 NS 复核
  - 有 sp= 对子域另设了 reject，需逐子域单独判
落地限制：
  - p=none 只保证"不因认证失败被拒收"，不保证进收件箱（无 DKIM 仍可能被降权）
  - 本机 25/587 出站常被运营商过滤，实操投递需自建 VPS MTA
  - 仅限授权演练；用真实用户邮箱群发属越权
EOF