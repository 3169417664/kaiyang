import re, requests
BUCKET="hank-apps-production-user-assets"
OBJ="Cloud_SQL_Export_2024-09-15 (15:39:25).sql"
URL="https://storage.googleapis.com/%s/%s"%(BUCKET, requests.utils.quote(OBJ))
S=requests.Session(); S.trust_env=False; H={"User-Agent":"curl/8.5.0"}
def rng(a,b):
    r=S.get(URL,headers=dict(H,Range="bytes=%d-%d"%(a,b)),timeout=120); assert r.status_code==206; return r.content
# 1) backward scan for table markers
pos=3731523784; marker=re.compile(rb'COPY public\.([a-z0-9_]+) \('); found={}
while pos>0 and 'users' not in found and len(found)<6:
    a=max(0,pos-2*1024*1024); d=rng(a,pos-1)
    for m in marker.finditer(d): found.setdefault(m.group(1).decode(), a+m.start())
    pos=a
print(found)   # {'zipcodes':3729266270,'users':3714751051}
start,end=found['users'],found['zipcodes']-1
raw=b''.join(rng(o,min(o+2*1024*1024-1,end)) for o in range(start,end+1,2*1024*1024))
hdr=raw.split(b'\n',1)[0].decode(); cols=[c.strip() for c in re.match(r'COPY public\.\w+ \((.*?)\) FROM stdin;',hdr).group(1).split(',')]
body=re.split(rb'\n\\\.\n',raw,1)[0].split(b'\n')[1:]
rows=[l.decode('utf-8','replace').split('\t') for l in body if l]
print(len(rows), cols[:5])