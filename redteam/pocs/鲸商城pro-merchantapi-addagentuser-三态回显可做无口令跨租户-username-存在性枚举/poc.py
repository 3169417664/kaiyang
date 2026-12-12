import json, ssl, http.client, random
ctx = ssl.create_default_context(); ctx.check_hostname=False; ctx.verify_mode=ssl.CERT_NONE
def rip(): return '.'.join(str(random.randint(1,254)) for _ in range(4))
def post(path, body, token, ip='16.162.16.241', host='f.sdyck.com'):
    c = http.client.HTTPSConnection(ip, 443, context=ctx, timeout=25)
    h = {'Content-Type':'application/json','Host':host,'User-Agent':'Mozilla/5.0',
         'X-Forwarded-For':rip(),'True-Client-IP':rip(),'Merchant-Token':token}
    c.request('POST','/merchantApi/'+path, json.dumps(body), headers=h)
    r = c.getresponse(); d = r.read(); c.close(); return r.status, d

TOKEN = '<merchant_token>'
for u in ['cand1','cand2']:
    st, d = post('MyAgent/addAgentUser', {'username': u}, TOKEN)
    txt = d.decode('utf8','replace')
    if 'success' in txt: print(u, 'EXISTS_NO_PARENT(writes rel)')
    elif '已是代理' in txt: print(u, 'EXISTS_HAS_PARENT')
    else: print(u, 'NOT_FOUND')
# 读自身下家网（含成交额/订单数/对接码）
st, d = post('MyParent/userList', {'current':1,'pageSize':100}, TOKEN)
print(json.loads(d)['data']['total'])