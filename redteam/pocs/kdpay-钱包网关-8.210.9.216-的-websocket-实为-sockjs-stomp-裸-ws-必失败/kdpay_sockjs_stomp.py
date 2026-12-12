import os,sys,json,time,random
for k in ('HTTP_PROXY','HTTPS_PROXY','ALL_PROXY','http_proxy','https_proxy','all_proxy'): os.environ.pop(k,None)
os.environ['NO_PROXY']='*'
import urllib.request, websocket

HOST = sys.argv[1] if len(sys.argv)>1 else '8.210.9.216'
UA = os.environ.get('ARTEX_UA','Mozilla/5.0')
srv  = '%03d' % random.randint(0,999)
sess = ''.join(random.choice('abcdefghijklmnopqrstuvwxyz012345') for _ in range(8))
uuid = 'artex-%d' % int(time.time())

def info(base):
    r = urllib.request.urlopen(urllib.request.Request('http://%s%s/info'%(HOST,base), headers={'User-Agent':UA}), timeout=10)
    return r.status, r.read().decode()

print('public/info', info('/websocket/public'))
try: print('ws/info', info('/websocket/ws'))
except Exception as e: print('ws/info ERR', e)

url = 'ws://%s/websocket/public/%s/%s/websocket?uuid=%s&t=%d' % (HOST,srv,sess,uuid,int(time.time()*1000))
print('URL', url)
ws = websocket.create_connection(url, timeout=8, header=['User-Agent: %s'%UA], suppress_origin=True)
ws.settimeout(5)
m = ws.recv(); print('<-', repr(m))            # expect 'o'
assert m[:1]=='o'
ws.send(json.dumps(['CONNECT\naccept-version:1.0,1.1,1.2\nheart-beat:10000,10000\n\n\u0000']))
m = ws.recv(); print('<-', repr(m))            # expect a["CONNECTED...user-name:<uuid>"]
# read-only subscribe (optional)
ws.send(json.dumps(['SUBSCRIBE\nid:sub-0\ndestination:/user/topic/service/online\nreceipt:1\n\n\u0000']))
t0=time.time()
while time.time()-t0 < 6:
    try: print('<-', repr(ws.recv()[:400]))
    except Exception as e: print('timeout', e); break
ws.close()