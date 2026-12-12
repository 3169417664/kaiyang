#!/usr/bin/env python3
# 仅用于授权目标。依赖：python3 标准库。
# OP_MSG(2013) + payload 用 base64 字符串（不要用 BinData，该服务端会错位解析）
import socket,struct,hashlib,hmac,base64,os,sys,re
H=(sys.argv[3] if len(sys.argv)>3 else '127.0.0.1', int(sys.argv[4]) if len(sys.argv)>4 else 27017)
def doc(d):
    b=b''
    for k,v in d.items():
        if isinstance(v,int): b+=b'\x10'+k.encode()+b'\x00'+struct.pack('<i',v)
        elif isinstance(v,bytes): b+=b'\x05'+k.encode()+b'\x00'+struct.pack('<i',len(v))+b'\x00'+v
        else:
            v=v.encode(); b+=b'\x02'+k.encode()+b'\x00'+struct.pack('<i',len(v)+1)+v+b'\x00'
    return struct.pack('<i',len(b)+5)+b+b'\x00'
def msg(d):
    body=struct.pack('<i',0)+b'\x00'+doc(d)
    return struct.pack('<iiii',16+len(body),1,0,2013)+body
class C:
    def __init__(s): s.s=socket.create_connection(H,6); s.s.settimeout(8)
    def call(s,d):
        s.s.sendall(msg(d)); r=b''
        try:
            while True:
                c=s.s.recv(65536)
                if not c: break
                r+=c
                if len(r)>=4 and struct.unpack('<i',r[:4])[0]<=len(r): break
        except Exception: pass
        return r
def b64(b): return base64.b64encode(b).decode()
def auth(user,pw,db='admin'):
    c=C(); nonce=base64.b64encode(os.urandom(18)).decode()
    first=("n=%s,r=%s"%(user,nonce)).encode()
    r=c.call({'saslStart':1,'mechanism':'SCRAM-SHA-256','payload':b64(b'n,,'+first),'$db':db})
    if b'payload\x00' not in r: return False,'USER_NOT_FOUND '+repr(r[-160:])
    i0=r.find(b'payload\x00'); L=struct.unpack('<i',r[i0+8:i0+12])[0]
    seg=base64.b64decode(r[i0+12:i0+12+L-1])
    rn=re.search(rb'r=([^,\x00"]+)',seg).group(1).decode()
    salt=base64.b64decode(re.search(rb's=([^,\x00"]+)',seg).group(1)); it=int(re.search(rb'i=(\d+)',seg).group(1))
    sp=hashlib.pbkdf2_hmac('sha256',pw.encode(),salt,it)
    ck=hmac.new(sp,b'Client Key','sha256').digest(); sk=hashlib.sha256(ck).digest()
    sf=seg[:seg.find(b',i=')]
    cfw=("c=biws,r=%s"%rn).encode(); am=first+b','+sf+b','+cfw
    proof=bytes(a^b for a,b in zip(ck,hmac.new(sk,am,'sha256').digest()))
    r2=c.call({'saslContinue':1,'conversationId':1,'payload':b64(cfw+b',p='+base64.b64encode(proof)),'$db':db})
    if b'\x01ok\x00\x01' in r2: return True,r2
    return False,'BAD_PASSWORD '+repr(r2[-160:])
if __name__=='__main__':
    ok,r=auth(sys.argv[1],sys.argv[2])
    print(('OK ' if ok else 'FAIL ')+sys.argv[1]+'/'+sys.argv[2], '' if ok else r)
    if ok: print(repr(C().call({'listDatabases':1,'$db':'admin'})[:1200]))
