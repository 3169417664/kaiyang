import json, time, hashlib, os, requests

JAR = 'jar.json'          # dict: cookie_name -> value，必须含 c_token
ck = json.load(open(JAR)); ct = ck['c_token']
S = requests.Session(); S.trust_env = False; S.proxies = {}; S.cookies.update(ck)
H = {'User-Agent': os.environ.get('ARTEX_UA','Mozilla/5.0'),
     'Origin': 'https://www.toobit.com', 'Referer': 'https://www.toobit.com/',
     'Accept': 'application/json, text/plain, */*'}
BASE = 'https://mapi.toobit.com'

def read(tag):
    u = f'{BASE}/capi/v1/futures/account/account_leverage?c_token={ct}&r=kb{tag}&symbol_id=BTC-SWAP-USDT&business_type=USDT'
    r = S.get(u, headers=H, timeout=25)
    print('READ', tag, r.status_code, r.text[:300])
    return r

def write(tag, lev):
    u = f'{BASE}/capi/v1/futures/account/adjust_leverage?c_token={ct}&r=kb{tag}'
    files = {'symbol_id': (None,'BTC-SWAP-USDT'), 'leverage': (None,str(lev)), 'business_type': (None,'USDT')}
    r = S.post(u, files=files, headers=H, timeout=25)
    print('WRITE', tag, lev, r.status_code, r.text[:300])
    return r

read('base'); time.sleep(3.2)
write('zero_direct', '0'); time.sleep(3.2)          # 预期 400 code=40001
write('tiny', '0.0000000000000000001'); time.sleep(3.2)  # 1e-19，预期 200
read('tiny_read'); time.sleep(3.2)                    # 预期 leverage="0"
write('over', '200.0001'); time.sleep(3.2)            # 预期 400 code=32145
write('restore', '20'); time.sleep(3.2)
read('final')                                         # 复原基线
