#!/usr/bin/env python3
# 依赖: pip install pyjwt cryptography requests
import sys, json, time, requests, jwt
key = open(sys.argv[1], 'rb').read()
email = sys.argv[2]
sid = sys.argv[3]

def token(scope):
    now = int(time.time())
    a = jwt.encode({'iss': email, 'scope': scope,
                    'aud': 'https://oauth2.googleapis.com/token',
                    'iat': now, 'exp': now + 3600}, key, algorithm='RS256')
    r = requests.post('https://oauth2.googleapis.com/token', timeout=30, data={
        'grant_type': 'urn:ietf:params:oauth:grant-type:jwt-bearer', 'assertion': a})
    j = r.json()
    print(f'[token] {scope} http={r.status_code} err={j.get("error")}')
    return j.get('access_token')

t = token('https://www.googleapis.com/auth/spreadsheets.readonly')
H = {'Authorization': 'Bearer ' + t}
meta = requests.get(f'https://sheets.googleapis.com/v4/spreadsheets/{sid}', headers=H, timeout=30).json()
print('title:', meta['properties']['title'])
for s in meta['sheets']:
    p = s['properties']
    print(' sheet', p['title'], p['gridProperties']['rowCount'], 'x', p['gridProperties']['columnCount'])
    r = requests.get(f'https://sheets.googleapis.com/v4/spreadsheets/{sid}/values/{requests.utils.quote(p["title"])}!A1:AA10000',
                     headers=H, timeout=120)
    v = r.json().get('values', [])
    print('  http', r.status_code, 'rows', len(v), 'header', v[0][:10] if v else None)
    json.dump(v, open(f'sheet_{p["title"]}.json', 'w'), ensure_ascii=False)

# 无害写验证：把标题原位写回原名
tw = token('https://www.googleapis.com/auth/spreadsheets')
body = {'requests': [{'updateSpreadsheetProperties': {
    'properties': {'title': meta['properties']['title']}, 'fields': 'title'}}]}
r = requests.post(f'https://sheets.googleapis.com/v4/spreadsheets/{sid}:batchUpdate',
                  headers={'Authorization': 'Bearer ' + tw}, json=body, timeout=30)
print('[write-probe] batchUpdate(no-op) http', r.status_code, r.text[:200])

# 项目边界探测
tc = token('https://www.googleapis.com/auth/cloud-platform')
for name, url in [
    ('storage-buckets', 'https://storage.googleapis.com/storage/v1/b?project=' + email.split('@')[1].split('.')[0]),
    ('crm-project', 'https://cloudresourcemanager.googleapis.com/v1/projects'),
    ('iam-sa', 'https://iam.googleapis.com/v1/projects/-/serviceAccounts'),
]:
    r = requests.get(url, headers={'Authorization': 'Bearer ' + tc}, timeout=30)
    print(f'[boundary] {name} http={r.status_code} {r.text[:150]}')