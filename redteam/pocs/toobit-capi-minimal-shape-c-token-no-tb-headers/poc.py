"""Toobit /capi 读面最小可用形状（2026-11-12 实测，uid 668541229）
正确：Cookie(au_token/au_token_v2/user_id/account_id/c_token) + inline query，且 c_token 为第一个参数
错误 A：额外带 r / Platform / tb-pv / tb-oh / tb-timestamp / tb-nonce / tb-sign-headers  → 400 code=30000 + 清 cookie
错误 B：c_token 放在其它 query 参数之后（如 ?r=..&c_token=..）                → 同样 400 code=30000 + 清 cookie
"""
import json, requests
jar = json.load(open('/opt/artex/data/tasks/11/26404/jar_C_26404.json'))
ck = '; '.join('%s=%s' % (k, v) for k, v in jar.items() if isinstance(v, str))
s = requests.Session(); s.trust_env = False
r = s.get('https://mapi.toobit.com/capi/v1/user/get_base_info?c_token=%s&r=qaXlive' % jar['c_token'],
          headers={'Cookie': ck, 'Origin': 'https://www.toobit.com',
                   'Referer': 'https://www.toobit.com/',
                   'User-Agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'},
          timeout=25)
print(r.status_code, r.text[:200])
