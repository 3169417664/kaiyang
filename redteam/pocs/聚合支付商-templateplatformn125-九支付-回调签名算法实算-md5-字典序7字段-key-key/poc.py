import hashlib

SIGN_FIELDS = ["pay_amount","pay_applydate","pay_bankcode","pay_callbackurl",
 "pay_memberid","pay_notifyurl","pay_orderid"] # pay_ip / pay_productname 不参与

def sign(d: dict, pay_key: str) -> str:
 # pay_key 必须取自该笔下单响应的 paymentMerchantKey（会轮换，2026-11-11 实测已由 …xbcgwq 变为 …xbycgwq）
 base = "&".join(f"{k}={d[k]}" for k in sorted(SIGN_FIELDS))
 return hashlib.md5(f"{base}&key={pay_key}".encode).hexdigest.upper

# 2026-11-11 实测样例（单 OPE1172074642）
# sign({pay_amount:"200.00", pay_applydate:"2026-11-11 01:02:41", pay_bankcode:"830",
# pay_callbackurl:"http://vifeapy.target161.example.com/payment_platform/pay/notice/synch",
# pay_memberid:"250562115",
# pay_notifyurl:"http://vifeapy.target161.example.com/payment_platform/pay/base/templateplatformN125/callback",
# pay_orderid:"OPE1172074642"}, "dsjba57khyka6q0wimewr0286xbycgwq")
# == "4ABF5055EBD5D410BA8EECF5FC65FB4F" (旧 key 得 41EB1024… 不匹配)
