import json,ssl,urllib.request,time
ctx=ssl.create_default_context(); op=urllib.request.build_opener(urllib.request.ProxyHandler({}),urllib.request.HTTPSHandler(context=ctx))
PROJ='<project-id>'
B=f'https://firestore.googleapis.com/v1/projects/{PROJ}/databases/(default)/documents'
def run(sq):
    r=urllib.request.Request(B+':runQuery',data=json.dumps({'structuredQuery':sq}).encode(),
        headers={'content-type':'application/json','user-agent':'M/5'})
    try:
        with op.open(r,timeout=60) as x: return x.status,x.read().decode()
    except urllib.error.HTTPError as e: return e.code,e.read().decode()
where={'fieldFilter':{'field':{'fieldPath':'visibility'},'op':'EQUAL','value':{'stringValue':'public'}}}
seen=set(); uids=set(); last=None; pages=0
while pages<200:
    sq={'from':[{'collectionId':'watchlists'}],'where':where,'limit':5000,
        'orderBy':[{'field':{'fieldPath':'__name__'},'direction':'ASCENDING'}]}
    if last: sq['startAt']={'values':[{'referenceValue':last}]}
    s,b=run(sq)
    if s!=200: print('stop',s,b[:150]); break
    rows=[x for x in json.loads(b) if 'document' in x]
    if not rows: break
    for x in rows:
        d=x['document']; n=d['name']
        if n in seen: continue
        seen.add(n); u=d.get('fields',{}).get('userId',{}).get('stringValue')
        if u: uids.add(u)
    last=rows[-1]['document']['name']; pages+=1
    print('page',pages,'docs',len(seen),'uids',len(uids),flush=True)
    if len(rows)<5000: break
print('total',len(seen),'unique_uids',len(uids))
# 单用户定向：composite AND(userId==X, visibility==public)