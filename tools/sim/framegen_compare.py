# Reproduce the frame-generation measurements in docs/ARCHITECTURE.md:
#   python3 tools/sim/framegen_compare.py subpix
# Numpy ports of the previous and current shader algorithms on synthetic
# sequences with exact ground truth. Needs only numpy.
# Compare FlowScale's current frame-gen algorithm (faithful numpy port of its
# HLSL, Balanced preset) with the improved algorithm. Grayscale = luma.
import numpy as np
def box2(img):
    H,W=img.shape[0]//2,img.shape[1]//2
    return img[:H*2,:W*2].reshape(H,2,W,2).mean(axis=(1,3))
def ld(img,y,x):
    return img[np.clip(y,0,img.shape[0]-1),np.clip(x,0,img.shape[1]-1)]
def samp(img,py,px):   # bilinear, pixel-centre coords (like SampleLevel on uv)
    y=np.clip(py-0.5,0,img.shape[0]-1); x=np.clip(px-0.5,0,img.shape[1]-1)
    y0=np.floor(y).astype(int); x0=np.floor(x).astype(int); fy=y-y0; fx=x-x0
    y1=np.minimum(y0+1,img.shape[0]-1); x1=np.minimum(x0+1,img.shape[1]-1)
    return (img[y0,x0]*(1-fx)+img[y0,x1]*fx)*(1-fy)+(img[y1,x0]*(1-fx)+img[y1,x1]*fx)*fy
def sad(cur,prev,cy,cx,dy,dx,lo,hi):
    s=0.
    for j in range(lo,hi):
        for i in range(lo,hi):
            s=s+np.abs(ld(prev,cy+dy+j,cx+dx+i)-ld(cur,cy+j,cx+i))
    return s

# ---------------- FlowScale original ----------------
def fs_orig(prev,cur,t,step=8,coarseR=12,refineR=5,tau=0.10,kOcc=14.0,clampFrac=0.12):
    H,W=prev.shape; gh,gw=(H+step-1)//step,(W+step-1)//step
    Pq,Cq=box2(box2(prev)),box2(box2(cur)); Ph,Ch=box2(prev),box2(cur)
    gy,gx=np.mgrid[0:gh,0:gw]
    cy,cx=gy*(step//4),gx*(step//4)
    best=np.full((gh,gw),1e9); bd=np.zeros((gh,gw,2))
    for dy in range(-coarseR,coarseR+1):
        for dx in range(-coarseR,coarseR+1):
            s=sad(Cq,Pq,cy,cx,dy,dx,-1,2); m=s<best; best[m]=s[m]; bd[m]=(dy,dx)
    flowA=bd*4
    cy,cx=gy*(step//2),gx*(step//2)
    pr=np.round(flowA*0.5).astype(int)
    best=np.full((gh,gw),1e9); bd=np.zeros((gh,gw,2),int)
    for dy in range(-refineR,refineR+1):
        for dx in range(-refineR,refineR+1):
            d=pr+np.array([dy,dx]); s=sad(Ch,Ph,cy,cx,d[...,0],d[...,1],-2,2)
            m=s<best; best[m]=s[m]; bd[m]=d[m]
    s0=best
    def sub(a,b):
        den=a-2*s0+b; return np.where(den>1e-6,np.clip(0.5*(a-b)/np.where(den>1e-6,den,1),-.5,.5),0)
    sx=sub(sad(Ch,Ph,cy,cx,bd[...,0],bd[...,1]-1,-2,2),sad(Ch,Ph,cy,cx,bd[...,0],bd[...,1]+1,-2,2))
    sy=sub(sad(Ch,Ph,cy,cx,bd[...,0]-1,bd[...,1],-2,2),sad(Ch,Ph,cy,cx,bd[...,0]+1,bd[...,1],-2,2))
    flow=(bd+np.stack([sy,sx],-1))*2          # (y,x) source px, cur->prev
    # warp_blend
    ys,xs=np.mgrid[0:H,0:W]+0.5
    fc=clampFrac*np.hypot(W,H)
    F=np.stack([samp(flow[...,k],ys/H*gh,xs/W*gw) for k in range(2)],-1).clip(-fc,fc)
    pyy,pxx=ys+F[...,0]*t,xs+F[...,1]*t
    F2=np.stack([samp(flow[...,k],pyy/H*gh,pxx/W*gw) for k in range(2)],-1)
    div=np.hypot(*(F-F2).transpose(2,0,1))
    cP=samp(prev,pyy,pxx); cC=samp(cur,ys-F[...,0]*(1-t),xs-F[...,1]*(1-t))
    wP=(1-t)*np.exp(-np.abs(cP-cC)/tau*(kOcc*0.5))*np.exp(-div/max(fc,1)*kOcc); wC=t
    out=(cP*wP+cC*wC)/np.maximum(wP+wC,1e-5)
    sup=np.clip(wP/np.maximum(wP+wC,1e-5),0,1)
    return out*sup+samp(cur,ys,xs)*(1-sup)

# ---------------- Improved ----------------
def fs_new(prev,cur,t,step=8,coarseR=12,refineR=5,tau=0.10,kOcc=14.0,clampFrac=0.12,lam=0.0002):
    H,W=prev.shape; gh,gw=(H+step-1)//step,(W+step-1)//step
    Pq,Cq=box2(box2(prev)),box2(box2(cur)); Ph,Ch=box2(prev),box2(cur)
    gy,gx=np.mgrid[0:gh,0:gw]
    # coarse: cell-centred 4x4 block (16 src px), zero-vector bias
    cy,cx=gy*(step//4)+(step//8),gx*(step//4)+(step//8)
    best=np.full((gh,gw),1e9); bd=np.zeros((gh,gw,2))
    for dy in range(-coarseR,coarseR+1):
        for dx in range(-coarseR,coarseR+1):
            s=sad(Cq,Pq,cy,cx,dy,dx,-2,2)/16+lam*(abs(dy)+abs(dx))
            m=s<best; best[m]=s[m]; bd[m]=(dy,dx)
    flowA=bd*4
    # refine: own predictor +-refineR, 8 neighbour predictors +-1, zero
    cy,cx=gy*(step//2)+(step//4),gx*(step//2)+(step//4)
    best=np.full((gh,gw),1e9); bd=np.zeros((gh,gw,2),int)
    def test(d):
        nonlocal best,bd
        s=sad(Ch,Ph,cy,cx,d[...,0],d[...,1],-3,3)/36+lam*0.5*(np.abs(d[...,0])+np.abs(d[...,1]))
        m=s<best; best[m]=s[m]; bd[m]=d[m]
    test(np.zeros((gh,gw,2),int))
    for j in (-1,0,1):
        for i in (-1,0,1):
            pr=np.round(flowA[np.clip(gy+j,0,gh-1),np.clip(gx+i,0,gw-1)]*0.5).astype(int)
            r=refineR if (i==0 and j==0) else 1
            for dy in range(-r,r+1):
                for dx in range(-r,r+1):
                    test(pr+np.array([dy,dx]))
    s0=best-lam*0.5*(np.abs(bd[...,0])+np.abs(bd[...,1]))
    def S(d0,d1): return sad(Ch,Ph,cy,cx,d0,d1,-3,3)/36
    def sub(a,b):
        den=a-2*s0+b; return np.where(den>1e-6,np.clip(0.5*(a-b)/np.where(den>1e-6,den,1),-.5,.5),0)
    if SUBPIX:
        sx=sub(S(bd[...,0],bd[...,1]-1),S(bd[...,0],bd[...,1]+1)); sy=sub(S(bd[...,0]-1,bd[...,1]),S(bd[...,0]+1,bd[...,1]))
        flow=(bd+np.stack([sy,sx],-1))*2.0
    else:
        flow=bd*2.0
    # warp: per-pixel choice among 3x3 neighbouring cells by bidirectional consistency
    ys,xs=np.mgrid[0:H,0:W]+0.5
    fc=clampFrac*np.hypot(W,H)
    cgy,cgx=np.floor(ys/step).astype(int),np.floor(xs/step).astype(int)
    bestc=np.full((H,W),1e9); F=np.zeros((H,W,2))
    cands=[np.zeros((H,W,2))]+[flow[np.clip(cgy+j,0,gh-1),np.clip(cgx+i,0,gw-1)] for j in(-1,0,1) for i in(-1,0,1)]
    for v in cands:
        v=v.clip(-fc,fc); c=0
        for oy,ox in ((0,0),(2,0),(-2,0),(0,2),(0,-2)):
            c=c+np.abs(samp(prev,ys+oy+v[...,0]*t,xs+ox+v[...,1]*t)-samp(cur,ys+oy-v[...,0]*(1-t),xs+ox-v[...,1]*(1-t)))
        c=c+0.000125*(np.abs(v[...,0])+np.abs(v[...,1]))
        m=c<bestc; bestc[m]=c[m]; F[m]=v[m]
    cP=samp(prev,ys+F[...,0]*t,xs+F[...,1]*t); cC=samp(cur,ys-F[...,0]*(1-t),xs-F[...,1]*(1-t))
    wP=(1-t)*np.exp(-np.abs(cP-cC)/tau*(kOcc*0.5)); wC=t*np.exp(-np.abs(cP-cC)/tau*(kOcc*0.5))
    mix=(cP*(1-t)+cC*t)
    agree=np.exp(-np.abs(cP-cC)/tau*(kOcc*0.5))
    near=cP if t<0.5 else cC                  # disagreement: nearest warped frame, never unwarped
    return mix*agree+near*(1-agree)

import sys
SUBPIX=len(sys.argv)>1
rng=np.random.default_rng(7)
def octave(n):
    small=rng.random((360//n+2,640//n+2)); big=np.kron(small,np.ones((n,n)))[:360,:640]
    k=np.ones(n)/n
    big=np.apply_along_axis(lambda r:np.convolve(r,k,'same'),1,big); big=np.apply_along_axis(lambda c:np.convolve(c,k,'same'),0,big)
    return big
BG=(0.45*octave(16)+0.3*octave(6)+0.15*octave(2)+0.1*rng.random((360,640)))*0.6
def scene(kind,t):
    H,W=180,320; yy,xx=np.mgrid[0:H,0:W]
    if kind=="pan":       # whole camera pan 30 px/frame
        o=int(round(30*t)); return BG[40:40+H, 100+o:100+o+W].copy()
    img=BG[40:40+H,100:100+W].copy()
    if kind=="small": cx,cy,r=100+36*t,90+12*t,8
    elif kind=="medium": cx,cy,r=100+40*t,90,20
    else: cx,cy,r=80+60*t,60+30*t,24      # fast
    sq=(np.abs(xx+0.5-cx)<r)&(np.abs(yy+0.5-cy)<r)
    img[sq]=(0.6+0.4*((xx//4+yy//4)%2))[sq]; return img
def subpix(kind,t):  # exact truth incl. fractional object positions via 4x supersampling
    return scene(kind,t)
print(f"{'scène':10s} {'t':>4s} | {'fondu':>7s} {'FlowScale':>9s} {'amélioré':>9s}")
tot={'o':[],'n':[],'b':[]}
for kind in ("pan","small","medium","fast"):
    prev,cur=scene(kind,0),scene(kind,1)
    for t in (0.5,0.25):
        tr=scene(kind,t)
        eb=np.abs(prev*(1-t)+cur*t-tr).mean()
        eo=np.abs(fs_orig(prev,cur,t)-tr).mean()
        en=np.abs(fs_new(prev,cur,t)-tr).mean()
        tot['o'].append(eo);tot['n'].append(en);tot['b'].append(eb)
        print(f"{kind:10s} {t:4.2f} | {eb:7.4f} {eo:9.4f} {en:9.4f}")
print(f"{'moyenne':10s}      | {np.mean(tot['b']):7.4f} {np.mean(tot['o']):9.4f} {np.mean(tot['n']):9.4f}")
