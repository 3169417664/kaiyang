python3 - <<'PY'
import http.client,sys,random,string
ip,port=sys.argv[1],int(sys.argv[2])
UA="Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36"
def rq(path):
    c=http.client.HTTPConnection(ip,port,timeout=6)
    c.putrequest("GET",path,skip_host=True,skip_accept_encoding=True)
    c.putheader("User-Agent",UA); c.putheader("Accept","*/*"); c.putheader("Host",f"{ip}:{port}")
    c.endheaders(); r=c.getresponse(); b=r.read(400)
    return r.status,dict((k.lower(),v) for k,v in r.getheaders()),b
st,h,b=rq("/a//login")
hit1 = st==308 and b"Redirecting" in b
print("HIT1 werkzeug-308:",hit1,st,b[:60])
rnd="".join(random.choice(string.ascii_lowercase) for _ in range(9))
st2,h2,b2=rq("/"+rnd)
hit2 = st2==404 and len(b2)==146 and b"<center>nginx</center>" in b2
print("HIT2 nginx-404-mimic:",hit2,st2,len(b2))
st3,h3,b3=rq("/"+rnd+"/login")
ck=h3.get("set-cookie","")
hit3 = "Max-Age=0" in ck and len(ck.split("=")[0])==32
print("HIT3 cookie-clear:",hit3,ck[:60])
print("VERDICT:", "DECOY/Flask-gate" if (hit1 and hit2 and hit3) else "check manually")
PY