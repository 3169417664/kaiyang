#!/usr/bin/env python3
# -*- coding: utf-8 -*-
# 支付宝证书模式 RSA2 免密代付（场景：配置端点泄露商户应用私钥）
# 依赖: pip install requests cryptography
import json, base64, hashlib, time, uuid, requests
from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import padding
from cryptography import x509

GATEWAY = "https://openapi.target86.example.com/gateway.do"
APP_ID = "<从 paymentConfig 取, 如 2021006xxxxxxxxxx>"
PRIV_PEM = open("priv.pem", "rb").read # 应用私钥 PKCS8
APP_CERT = open("app_cert.pem", "rb").read # 应用公钥证书
ROOT_CERT = open("root_cert.pem", "rb").read # 支付宝根证书

def cert_sn(pem):
 c = x509.load_pem_x509_certificate(pem)
 # issuer 按证书原始顺序、无空格、逗号连接，不反转
 issuer = ",".join(f"{a.rfc4514_attribute_name}={a.value}" for a in c.issuer)
 return hashlib.md5((issuer + str(c.serial_number)).encode).hexdigest

APP_CERT_SN = cert_sn(APP_CERT)
ROOT_CERT_SN = cert_sn(ROOT_CERT) # 多张根证书用 "_" 连接
KEY = serialization.load_pem_private_key(PRIV_PEM, password=None)

def call(method, biz_content):
 params = {
 "app_id": APP_ID, "method": method, "format": "JSON",
 "charset": "utf-8", "sign_type": "RSA2",
 "timestamp": time.strftime("%Y-%m-%d %H:%M:%S"), "version": "1.0",
 "app_cert_sn": APP_CERT_SN, "alipay_root_cert_sn": ROOT_CERT_SN,
 "biz_content": json.dumps(biz_content, ensure_ascii=False, separators=(",", ":")),
 }
 # 待签串：除 sign 外非空参数按 key 升序 k=v&...（中文不 urlencode）
 sign_str = "&".join(f"{k}={params[k]}" for k in sorted(params) if params[k] != "")
 params["sign"] = base64.b64encode(
 KEY.sign(sign_str.encode("utf-8"), padding.PKCS1v15, hashes.SHA256)).decode
 # ★charset 放 URL query，其余走 body
 r = requests.post(f"{GATEWAY}?charset=utf-8", data=params,
 timeout=20, proxies={"http": None, "https": None},
 headers={"User-Agent": "Mozilla/5.0"})
 d = r.json
 return d.get(method.replace(".", "_") + "_response", d)

# STEP3 验活（只读）
print(call("alipay.fund.trans.scene.query",
 {"product_code": "MERCHANT_TRANSFER", "biz_scene": "SCENE_MANAGE"}))
print(call("alipay.fund.account.query",
 {"alipay_user_id": "<商户PID>", "account_type": "ACCTRANS_ACCOUNT"}))

# STEP4 实发一笔（真实付款，谨慎）
out_biz_no = "ATXP" + uuid.uuid4.hex[:20].upper
r = call("alipay.fund.trans.uni.transfer", {
 "out_biz_no": out_biz_no, "trans_amount": "0.10",
 "product_code": "TRANS_ACCOUNT_NO_PWD", "biz_scene": "DIRECT_TRANSFER",
 "order_title": "佣金结算", "transfer_scene_name": "佣金报酬",
 "transfer_scene_report_infos": [{"info_type": "佣金报酬说明", "info_content": "佣金"}],
 "payee_info": {"identity": "<真实支付宝登录名>", "identity_type": "ALIPAY_LOGON_ID",
 "name": "<收款方精确姓名>"},
})
print(out_biz_no, r)

# STEP5 到账核验
print(call("alipay.fund.trans.common.query",
 {"out_biz_no": out_biz_no, "product_code": "TRANS_ACCOUNT_NO_PWD",
 "biz_scene": "DIRECT_TRANSFER"}))
print(call("alipay.fund.account.query",
 {"alipay_user_id": "<商户PID>", "account_type": "ACCTRANS_ACCOUNT"}))
