#!/usr/bin/env python3
# 核心骨架（完整版见 /opt/artex/data/tasks/5/i3416/dnsfull.py）
import socket, struct, random, json, time, threading
QT = {"A":1,"NS":2,"CNAME":5,"SOA":6,"MX":15,"TXT":16,"AAAA":28,"SRV":33,
      "NAPTR":35,"CAA":257,"DS":43,"DNSKEY":48,"ANY":255,"AXFR":252,"NSEC":47,"NSEC3":50}

def enc_name(n):
    o=b""
    for lb in n.rstrip(".").split("."):
        b=lb.encode("latin1"); o+=bytes([len(b)])+b
    return o+b"\x00" if n.rstrip(".") else b"\x00"

def build_query(qname,qtype,do=False,qid=None):
    qid=qid if qid is not None else random.randint(0,0xffff)
    hdr=struct.pack("!HHHHHH",qid,0,1,0,0,1)                    # RD=0 直问权威
    q=enc_name(qname)+struct.pack("!HH",qtype,1)
    opt=b"\x00"+struct.pack("!HHIH",41,4096,0x8000 if do else 0,0)
    return hdr+q+opt

def dec_name(d,off,depth=0):
    lbs=[]
    while off<len(d):
        l=d[off]
        if l==0: off+=1; break
        if l&0xc0==0xc0:
            ptr=((l&0x3f)<<8)|d[off+1]
            if depth<8:
                s,_=dec_name(d,ptr,depth+1)
                if s: lbs.append(s)
            off+=2; break
        lbs.append(d[off+1:off+1+l].decode("latin1","replace")); off+=1+l
    return ".".join(x for x in lbs if x),off

def parse_rdata(d,off,rdlen,t):
    end=off+rdlen
    if t==1: return socket.inet_ntoa(d[off:off+4])
    if t==28: return socket.inet_ntop(socket.AF_INET6,d[off:off+16])
    if t in (2,5,12): return dec_name(d,off)[0]
    if t==6:
        m,o1=dec_name(d,off); r,o2=dec_name(d,o1)
        s,rf,rt,ex,mi=struct.unpack("!IIIII",d[o2:o2+20]); return f"{m} {r} {s} {rf} {rt} {ex} {mi}"
    if t==15: return f"{struct.unpack('!H',d[off:off+2])[0]} {dec_name(d,off+2)[0]}"
    if t==16:
        o=[];i=off
        while i<end:
            l=d[i];i+=1;o.append(d[i:i+l].decode("utf-8","replace"));i+=l
        return "".join(o)
    if t==33:
        p,w,pt=struct.unpack("!HHH",d[off:off+6]); return f"{p} {w} {pt} {dec_name(d,off+6)[0]}"
    return d[off:end].hex()

def parse_msg(d):
    if len(d)<12: return None
    tid,fl,qd,an,ns,ar=struct.unpack("!HHHHHH",d[:12])
    out={"rcode":fl&0xf,"tc":bool(fl&0x200),"answers":[],"authority":[],"additional":[]}
    off=12
    for _ in range(qd): _,off=dec_name(d,off); off+=4
    for key,cnt in (("answers",an),("authority",ns),("additional",ar)):
        for _ in range(cnt):
            nm,off=dec_name(d,off)
            t,c,ttl,rl=struct.unpack("!HHIH",d[off:off+10]); off+=10
            v=parse_rdata(d,off,rl,t) if rl else ""; off+=rl
            out[key].append({"name":nm,"type":t,"ttl":ttl,"value":v})
    return out

def udp(ip,qname,qt,timeout=3.0,do=False):
    q=build_query(qname,qt,do); s=socket.socket(socket.AF_INET,socket.SOCK_DGRAM); s.settimeout(timeout)
    try:
        s.sendto(q,(ip,53)); d,_=s.recvfrom(4096); return parse_msg(d)
    finally: s.close()

def tcp(ip,qname,qt,timeout=5.0,do=False):
    q=build_query(qname,qt,do); s=socket.create_connection((ip,53),timeout=timeout); s.settimeout(timeout)
    try:
        s.sendall(struct.pack("!H",len(q))+q)
        n=struct.unpack("!H",s.recv(2))[0]; buf=b""
        while len(buf)<n: buf+=s.recv(n-len(buf))
        return parse_msg(buf)
    finally: s.close()

def ask(ip,qname,qt,timeout=3.0,do=False):
    try:
        r=udp(ip,qname,qt,timeout,do)
        if r and r.get("tc"): r=tcp(ip,qname,qt,max(timeout,5),do)
        return r
    except Exception:
        try: return tcp(ip,qname,qt,5,do)
        except Exception as e: return {"rcode":-1,"error":str(e),"answers":[],"authority":[],"additional":[]}

def axfr(ip,zone,timeout=12):
    q=build_query(zone,252)[:-11]  # 去掉 OPT
    s=socket.create_connection((ip,53),timeout=timeout); s.settimeout(timeout); recs=[]; soa=0; msgs=0
    try:
        s.sendall(struct.pack("!H",len(q))+q)
        while True:
            n=struct.unpack("!H",s.recv(2))[0]; buf=b""
            while len(buf)<n:
                c=s.recv(n-len(buf))
                if not c: raise IOError("eof")
                buf+=c
            m=parse_msg(buf); msgs+=1; recs+=m["answers"]
            soa+=sum(1 for r in m["answers"] if r["type"]==6)
            if soa>=2 or msgs>200: break
        return {"ok":True,"count":len(recs),"soa":soa}
    except Exception as e:
        return {"ok":False,"error":str(e),"count":len(recs)}

if __name__=="__main__":
    # 用法示例
    ns_ip="92.223.100.53"
    for qt in ("SOA","NS","A","AAAA","CNAME","MX","TXT","CAA","DNSKEY","DS"):
        r=ask(ns_ip,"bghz.cc",QT[qt],do=qt in ("DNSKEY","DS"))
        print(qt,r["rcode"],[a["value"] for a in r["answers"]])
    print("AXFR:",axfr(ns_ip,"bghz.cc"))