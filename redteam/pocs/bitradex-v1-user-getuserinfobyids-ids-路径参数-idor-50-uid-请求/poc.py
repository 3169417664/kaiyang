#!/usr/bin/env python3
"""BitradeX /v1/user/getUserInfoByIds/{ids} IDOR bulk exporter.
Usage: python3 bulk_export.py <uid_file> [--token TOKEN] [--batch 50] [--limit N] [--sleep 3]
Each line of uid_file: one numeric uid. Writes uid->userName/regTime records to out.jsonl.
Requires any ordinary account accessToken (accountLevel=1)."""
import json,sys,time,argparse,requests
p=argparse.ArgumentParser()
p.add_argument('uidfile'); p.add_argument('--token'); p.add_argument('--batch',type=int,default=50)
p.add_argument('--limit',type=int,default=0); p.add_argument('--sleep',type=float,default=3.0)
p.add_argument('--base',default='https://www.bitradex.ai'); p.add_argument('--out',default='out.jsonl')
a=p.parse_args()
tok=a.token or json.load(open('/opt/artex/data/tasks/7/i8078/creds.json'))['accessToken']
uids=[]
for line in open(a.uidfile):
    s=line.strip()
    if s.isdigit(): uids.append(int(s))
if a.limit: uids=uids[:a.limit]
H={'device':'web','lang':'en','User-Agent':'Mozilla/5.0','Authorization':'Bearer '+tok}
ok=0
for i in range(0,len(uids),a.batch):
    ids=uids[i:i+a.batch]
    url=a.base+'/v1/user/getUserInfoByIds/'+','.join(map(str,ids))
    try:
        r=requests.get(url,headers=H,timeout=60); data=(r.json().get('data') or []) if r.status_code==200 else []
    except Exception as e:
        data=[]; print('ERR',i,e)
    with open(a.out,'a') as f: f.write(json.dumps({'asked':ids,'got':data},ensure_ascii=False)+'\n')
    ok+=len(data); print('batch %d asked=%d got=%d total=%d'%(i//a.batch,len(ids),len(data),ok),flush=True)
    time.sleep(a.sleep)
print('DONE asked=%d got=%d'%(len(uids),ok))