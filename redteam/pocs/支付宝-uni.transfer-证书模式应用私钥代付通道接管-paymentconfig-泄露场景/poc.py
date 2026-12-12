#!/usr/bin/env python3
# -*- coding: utf-8 -*-
# 支付宝 uni.transfer 证书模式签名器（正确 charset 处理）——由实测定型
import json,uuid,time,base64,requests,ap
from cryptography.hazmat.primitives.asymmetric import padding
from cryptography.hazmat.primitives import hashes

def sign_params(p):
 c="&".join("%s=%s"%(k,p[k]) for k in sorted(p) if k!="sign" and p[k] not in (None,""))
 return base64.b64encode(ap.key.sign(c.encode("utf-8"),padding.PKCS1v15,hashes.SHA256)).decode

def transfer(scene,infos,amount="0.1",product="TRANS_ACCOUNT_NO_PWD",
 payee="<RECEIVER_PID>",identity_type="ALIPAY_USER_ID",name=None,order_title="测试"):
 payee_info={"identity":payee,"identity_type":identity_type}
 if name: payee_info["name"]=name
 biz={"out_biz_no":"KQG"+uuid.uuid4.hex[:16].upper,"trans_amount":amount,
 "product_code":product,"biz_scene":"DIRECT_TRANSFER","order_title":order_title,
 "payee_info":payee_info,
 "transfer_scene_name":scene,"transfer_scene_report_infos":infos}
 p={"app_id":ap.APP_ID,"method":"alipay.fund.trans.uni.transfer","format":"JSON","charset":"utf-8",
 "sign_type":"RSA2","timestamp":time.strftime("%Y-%m-%d %H:%M:%S"),"version":"1.0",
 "app_cert_sn":ap.sn_app('A'),"alipay_root_cert_sn":ap.sn_root,
 "biz_content":json.dumps(biz,ensure_ascii=False,separators=(',',':'))}
 p["sign"]=sign_params(p)
 url=ap.GW+"?charset=utf-8"
 body={k:v for k,v in p.items if k!="charset"}
 r=requests.post(url,data=body,timeout=20,headers={"User-Agent":"Mozilla/5.0"})
 d=json.loads(r.text); resp=d.get("alipay_fund_trans_uni_transfer_response",d)
 return {k:resp.get(k) for k in ("code","msg","sub_code","sub_msg","order_id","pay_fund_order_id","status")}

# scene.query 正确调用: biz_content={"product_code":"MERCHANT_TRANSFER","biz_scene":"SCENE_MANAGE"}
