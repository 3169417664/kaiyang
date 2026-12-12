# decoder.py —— deSEC 音频验证码解码（numpy only）
import wave, os, numpy as np
DATA='/tmp/capsrc/x/captcha/data'   # 来自 pip 包 captcha 0.7.1 的 data/ 目录
SR=8000
def read_wav(p):
    w=wave.open(p); n=w.getnframes()
    d=np.frombuffer(w.readframes(n),dtype=np.uint8).astype(np.float64)
    w.close(); return d-128.0
def change_speed(body, speed=1.0):
    if speed==1.0: return body.copy()
    length=int(len(body)*speed); rv=np.empty(length); step=0.0
    for v in body:
        i=int(step)
        while i<int(step+speed) and i<length:
            rv[i]=v; i+=1
        step+=speed
    return rv
TEMPL={c:read_wav(os.path.join(DATA,c,'default.wav')) for c in '0123456789'}
def ncc_fft(x,t):
    L=len(t); N=len(x); nfft=1
    while nfft<N+L: nfft<<=1
    X=np.fft.rfft(x,nfft); T=np.fft.rfft(t[::-1],nfft)
    corr=np.fft.irfft(X*T,nfft)[L-1:N]
    cs=np.concatenate(([0.],np.cumsum(x))); cs2=np.concatenate(([0.],np.cumsum(x*x)))
    sx=cs[L:]-cs[:-L]; sq=cs2[L:]-cs2[:-L]
    st=t.sum(); st2=np.dot(t,t)
    vx=np.maximum(L*sq-sx*sx,1e-9); vt=max(L*st2-st*st,1e-9)
    return (L*corr-sx*st)/np.sqrt(vx*vt)
def decode_top8(x):
    keys=list(TEMPL); scores={}
    for c,t in TEMPL.items():
        best=np.full(len(x),-1.); 
        for si in range(31):
            r=ncc_fft(x,change_speed(t,(90+si)/100.0))
            if len(r)==0: continue
            m=r>best[:len(r)]
            if m.any():
                idx=np.nonzero(m)[0]; best[idx]=r[idx]
        scores[c]=best
    stack=np.vstack([scores[c] for c in keys]); bi=np.argmax(stack,0); bv=stack.max(0)
    chosen=[]
    for k in np.argsort(bv)[::-1]:
        if bv[k]<0.25: break
        if all(abs(k-c)>int(SR*0.6) for c in chosen): chosen.append(k)
        if len(chosen)>=12: break
    seq8=sorted(sorted([(k,keys[bi[k]],float(bv[k])) for k in chosen],key=lambda z:-z[2])[:8])
    return ''.join(c for _,c,_ in seq8), seq8
# 用法: pred,peaks=decode_top8(read_wav('cap.wav'))  # 8 位数字