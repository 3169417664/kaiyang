#!/usr/bin/env python3
# 说明：证书模式 RSA2 签名核心（证书模式用 app_cert_sn 替代 public_key）。
# 完整实现参考 KB#643 / KB#645 的 call()；此处给出本例实测成功的最小骨架。
import json, base64, hashlib, time, uuid, requests
from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import padding
from cryptography import x509

GATEWAY = "https://openapi.alipay.com/gateway.do"
APP_ID = "<REDACTED>"          # 从 paymentConfig 取
PRIV_KEY_PEM = open("priv.pem", "rb").read()
APP_CERT_PEM = open("app_cert.pem", "rb").read()
ROOT_CERT_PEM = open("root_cert.pem", "rb").read()

def cert_sn(pem):
    c = x509.load_pem_x509_certificate(pem)
    issuer = ",".join(f"{a.rfc4514_attribute_name}={a.value}" for a in c.issuer)  # 顺序不反转、无空格
    return hashlib.md5((issuer + str(c.serial_number)).encode()).hexdigest()

APP_CERT_SN = cert_sn(APP_CERT_PEM)      # 本例 99e0b6a2cf79378ebd0773256aa1cb18
ROOT_CERT_SN = cert_sn(ROOT_CERT_PEM)    # 多张根证书用 _ 连接

KEY = serialization.load_pem_private_key(PRIV_KEY_PEM, password=None)

def call(method, biz_content):
    params = {
        "app_id": APP_ID, "method": method, "format": "JSON",
        "charset": "utf-8", "sign_type": "RSA2", "timestamp": time.strftime("%Y-%m-%d %H:%M:%S"),
        "version": "1.0", "app_cert_sn": APP_CERT_SN, "alipay_root_cert_sn": ROOT_CERT_SN,
        "biz_content": json.dumps(biz_content, separators=(",", ":"), ensure_ascii=False),
    }
    # 待签串：除 sign 外非空参数按 key 升序 k=v&...（值原样，不 urlencode）
    sign_str = "&".join(f"{k}={params[k]}" for k in sorted(params) if params[k] != "")
    sig = <REDACTED>(KEY.sign(sign_str.encode("utf-8"), padding.PKCS1v15(), hashes.SHA256())).decode()
    params["sign"] = sig
    # 关键：charset 等放 URL query
    r = requests.post(f"{GATEWAY}?charset=utf-8", data=params,
                      proxies={"http": None, "https": None}, timeout=15)
    return r.json()

# STEP2 场景验活
print(call("alipay.fund.trans.scene.query", {"biz_scene": "SCENE_MANAGE", "product_code": "MERCHANT_TRANSFER"}))
# STEP3 余额
print(call("alipay.fund.account.query", {"alipay_user_id": "2088711077226470", "account_type": "ACCTRANS_ACCOUNT"}))
# STEP4 对账单 URL -> 下载 zip / GBK CSV
print(call("alipay.data.dataservice.bill.downloadurl.query", {"bill_type": "signcustomer", "bill_date": "2026-10-28"}))
# STEP5 oracle/边界探测（仅探测）
print(call("alipay.fund.trans.uni.transfer", {
    "out_biz_no": "ATXP" + uuid.uuid4().hex[:20], "trans_amount": "0.10",
    "product_code": "TRANS_ACCOUNT_NO_PWD", "biz_scene": "DIRECT_TRANSFER",
    "transfer_scene_name": "佣金报酬",
    "transfer_scene_report_infos": [{"info_type": "佣金报酬说明", "info_content": "佣金"}],
    "payee_info": {"identity": "<REDACTED>", "identity_type": "ALIPAY_USER_ID"},
}))