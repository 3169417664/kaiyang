import socket, ssl, re, time, os, sys
IPS=["43.169.13.108","43.169.14.108"]
SNI="m.theblockbeats.info"
UA=os.environ.get("ARTEX_UA","Mozilla/5.0")
def probe(host, path="/"):
    err=""
    for ip in IPS:
        try:
            ctx=ssl.create_default_context(); ctx.check_hostname=False; ctx.verify_mode=ssl.CERT_NONE
            s=socket.create_connection((ip,443),timeout=10); ss=ctx.wrap_socket(s,server_hostname=SNI)
            ss.sendall((f"GET {path} HTTP/1.1\r\nHost: {host}\r\nUser-Agent: {UA}\r\nAccept: */*\r\nConnection: close\r\n\r\n").encode())
            data=b""; ss.settimeout(12)
            while len(data)<300000:
                c=ss.recv(65536)
                if not c: break
                data+=c
            ss.close()
            hdr,_,body=data.partition(b"\r\n\r\n"); lines=hdr.decode("latin-1").split("\r\n")
            m=re.match(r"HTTP/\d\.\d (\d+)",lines[0]) if lines else None
            hd={}
            for l in lines[1:]:
                if ":" in l:
                    k,v=l.split(":",1); hd[k.strip().lower()]=v.strip()
            tm=re.search(r"<title[^>]*>(.*?)</title>",body.decode("utf-8","ignore"),re.S|re.I)
            return dict(host=host,ip=ip,code=int(m.group(1)) if m else None,length=len(body),
                        server=hd.get("server",""),ctype=hd.get("content-type",""),
                        loc=hd.get("location",""),title=tm.group(1).strip()[:100] if tm else "")
        except Exception as e:
            err=str(e)
    return dict(host=host,code=None,err=err)
for n in [l.strip() for l in open(sys.argv[1]) if l.strip()]:
    h=n if "." in n else n+".target.tld"
    print(probe(h), flush=True); time.sleep(3)