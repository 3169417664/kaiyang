#!/usr/bin/env python3
# usage: curl ... -o chal.html <url> ; python3 solve3.py chal.html
import re, subprocess, sys, os
RES = ['--resolve', 'webmail.gcrig.com:2096:103.109.101.18']
UA = os.environ.get('ARTEX_UA', 'Mozilla/5.0')
BASE = 'https://webmail.gcrig.com:2096'
def curl(a): return subprocess.run(['curl','-sS','-k']+RES+['-A',UA,'--max-time','30']+a, capture_output=True)
def ev(e): return subprocess.run(['node','-e','console.log(Number('+e+'))'],capture_output=True,text=True,timeout=20).stdout.strip()
body=open(sys.argv[1] if len(sys.argv)>1 else 'chal.html',encoding='utf-8',errors='replace').read()
ts=re.search(r"'ts','(\d+)'",body); tp=re.search(r"T='([^']+)'",body); cv=re.search(r"C='([^']+)'",body)
iE=body.find('E=+'); iE2=body.find(',l=window',iE); iN=body.find('n=+'); iN2=body.find(",A='wsidchk'",iN)
assert ts and tp and cv and 0<iE<iE2 and 0<iN<iN2, 'PARSEFAIL'
ws=str(int(ev(body[iE+3:iE2]))+int(ev(body[iN+3:iN2])))
q='?id=7fa3b767c460b54a2be4d49030b349c7&ts=%s&wsidchk=%s&pdata=%s&cttl=0'%(ts.group(1),ws,cv.group(1))
print(curl(['-b','jar.txt','-c','jar.txt','-o','cb.html','-w','%{http_code} %{size_download}',BASE+tp.group(1)+q]).stdout.decode())
