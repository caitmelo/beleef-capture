# Faithful Python mirror of ScanImport.swift + PlanTopology.swift, to check the logic on the sample.
import json, math, sys, uuid
P=lambda x,y:(x,y)
def sub(a,b):return(a[0]-b[0],a[1]-b[1])
def add(a,b):return(a[0]+b[0],a[1]+b[1])
def mul(a,s):return(a[0]*s,a[1]*s)
def dot(a,b):return a[0]*b[0]+a[1]*b[1]
def L(a):return math.hypot(*a)
def nrm(a):l=L(a);return (a[0]/l,a[1]/l) if l>1e-12 else (0,0)
def dist(a,b):return L(sub(a,b))
def proj(p,a,b):return dot(sub(p,a),nrm(sub(b,a)))
def segd(p,a,b):
    ab=sub(b,a);l2=dot(ab,ab)
    if l2<1e-12:return dist(p,a)
    t=min(1,max(0,dot(sub(p,a),ab)/l2));return dist(p,add(a,mul(ab,t)))
def sarea(poly):
    s=0
    for i in range(len(poly)):
        a=poly[i];b=poly[(i+1)%len(poly)];s+=a[0]*b[1]-a[1]*b[0]
    return s/2
def contains(poly,p):
    ins=False;j=len(poly)-1
    for i in range(len(poly)):
        a=poly[i];b=poly[j]
        if (a[1]>p[1])!=(b[1]>p[1]):
            x=(b[0]-a[0])*(p[1]-a[1])/(b[1]-a[1])+a[0]
            if p[0]<x: ins=not ins
        j=i
    return ins
def extents(poly):
    best=(1,0);bl=-1
    for i in range(len(poly)):
        e=sub(poly[(i+1)%len(poly)],poly[i])
        if L(e)>bl:bl=L(e);best=nrm(e)
    n=(-best[1],best[0])
    us=[dot(p,best) for p in poly];vs=[dot(p,n) for p in poly]
    a=max(us)-min(us);b=max(vs)-min(vs);return max(a,b),min(a,b)

d=json.load(open(sys.argv[1]));body=d.get('structure',d)
def surf(it):
    t=it['transform'];dims=it['dimensions']
    ax=nrm((t[0],t[2]));c=(t[12],t[14]);w=dims[0]
    return dict(c=c,ax=ax,w=w,h=dims[1],cy=t[13],a=sub(c,mul(ax,w/2)),b=add(c,mul(ax,w/2)))
walls=[surf(x) for x in body['walls'] if x['dimensions'][0]>=0.15]
import random
GAPS='--nogaps' not in sys.argv
if '--pull' in sys.argv:
    k=float(sys.argv[sys.argv.index('--pull')+1])
    walls=[dict(w,a=add(w['a'],mul(w['ax'],k)),b=sub(w['b'],mul(w['ax'],k)),w=w['w']-2*k) for w in walls if w['w']>2*k+0.3]
if '--break' in sys.argv:
    random.seed(int(sys.argv[sys.argv.index('--break')+1]))
    broken=[]
    for w in walls:
        # pull each end back by up to 45 cm
        ca=random.uniform(0,0.45); cb=random.uniform(0,0.45)
        a=add(w['a'],mul(w['ax'],ca)); b=sub(w['b'],mul(w['ax'],cb))
        if dist(a,b)<0.3: continue
        if dist(a,b)>3 and random.random()<0.25:
            # cut a 0.9 m doorway gap out of the middle
            m=dist(a,b)/2
            broken.append(dict(w,a=a,b=add(a,mul(w['ax'],m-0.45)),w=m-0.45))
            broken.append(dict(w,a=add(a,mul(w['ax'],m+0.45)),b=b,w=dist(a,b)-m-0.45))
        else: broken.append(dict(w,a=a,b=b,w=dist(a,b)))
    walls=broken
doors=[surf(x) for x in body['doors']]+[surf(x) for x in body['windows']]
cat=lambda v: v if isinstance(v,str) else list(v.keys())[0]
objs=[dict(cat=cat(o['category']),c=(o['transform'][12],o['transform'][14])) for o in body['objects']]
secs=[dict(l=s['label'],c=(s['center'][0],s['center'][2])) for s in body['sections']]
# squaring angle
sx=sy=0
for w in walls:
    a=math.atan2(w['ax'][1],w['ax'][0]);sx+=math.cos(4*a)*w['w'];sy+=math.sin(4*a)*w['w']
ang=-math.atan2(sy,sx)/4
print('squaring angle deg',math.degrees(ang))
# snap walls to the house's two directions (mirrors PlanBuilder.snapToAxes)
MERGE=float(sys.argv[sys.argv.index("--merge")+1]) if "--merge" in sys.argv else 0.12
def snap_axes(walls,dom,tol=math.radians(7)):
    q=math.pi/2;n=0;fam=[None]*len(walls)
    for i,w in enumerate(walls):
        a=math.atan2(w['ax'][1],w['ax'][0]);k=round((a-dom)/q);diff=(a-dom)-k*q
        if abs(diff)>tol: continue
        t=dom+k*q
        if abs(diff)>1e-4:
            w['ax']=(math.cos(t),math.sin(t));n+=1
        fam[i]=abs(int(k))%2
    u=(math.cos(dom),math.sin(dom));v=(-math.sin(dom),math.cos(dom))
    for f_ in (0,1):
        al,ac=(u,v) if f_==0 else (v,u)
        ids=[i for i in range(len(walls)) if fam[i]==f_]
        par=list(range(len(ids)))
        def fd(i):
            while par[i]!=i: par[i]=par[par[i]];i=par[i]
            return i
        for x in range(len(ids)):
            for y in range(x+1,len(ids)):
                p,qq=walls[ids[x]],walls[ids[y]]
                if abs(dot(p['c'],ac)-dot(qq['c'],ac))>MERGE: continue
                gap=abs(dot(p['c'],al)-dot(qq['c'],al))-(p['w']+qq['w'])/2
                if gap>0.6: continue
                a,b=fd(x),fd(y)
                if a!=b: par[b]=a
        gr={}
        for x in range(len(ids)): gr.setdefault(fd(x),[]).append(ids[x])
        for m in gr.values():
            if len(m)<2: continue
            line=sum(dot(walls[i]['c'],ac)*walls[i]['w'] for i in m)/sum(walls[i]['w'] for i in m)
            for i in m:
                off=line-dot(walls[i]['c'],ac);walls[i]['c']=add(walls[i]['c'],mul(ac,off))
    for w in walls:
        w['a']=sub(w['c'],mul(w['ax'],w['w']/2));w['b']=add(w['c'],mul(w['ax'],w['w']/2))
    return n
if '--nosnap' not in sys.argv:
    for w in walls: w['c']=mul(add(w['a'],w['b']),0.5)
    print('walls squared',snap_axes(walls,-ang))
# cluster
ends=[];[ends.extend([w['a'],w['b']]) for w in walls]
par=list(range(len(ends)))
def f(i):
    while par[i]!=i: par[i]=par[par[i]];i=par[i]
    return i
for i in range(len(ends)):
    for j in range(i+1,len(ends)):
        if dist(ends[i],ends[j])<=0.25:
            a,b=f(i),f(j)
            if a!=b:par[b]=a
g={};sums=[];cnt=[];idx=[0]*len(ends)
for i in range(len(ends)):
    r=f(i)
    if r not in g:g[r]=len(sums);sums.append((0,0));cnt.append(0)
    k=g[r];sums[k]=add(sums[k],ends[i]);cnt[k]+=1;idx[i]=k
C=[mul(sums[k],1/cnt[k]) for k in range(len(sums))]
segs=[(idx[2*i],idx[2*i+1]) for i in range(len(walls)) if idx[2*i]!=idx[2*i+1]]
tol=0.2;ch=True;ps=0
while ch and ps<8:
    ch=False;ps+=1;out=[]
    for a,b in segs:
        pa,pb=C[a],C[b];ln=dist(pa,pb);best=None
        for k,c in enumerate(C):
            if k in(a,b):continue
            t=proj(c,pa,pb)
            if not(t>tol and t<ln-tol):continue
            on=add(pa,mul(nrm(sub(pb,pa)),t))
            if dist(c,on)>tol:continue
            if best is None or t<best[1]:best=(k,t)
        if best:
            k,t=best;C[k]=add(pa,mul(nrm(sub(pb,pa)),t));out+= [(a,k),(k,b)];ch=True
        else: out.append((a,b))
    segs=out

def closegaps(C,segs,reach=1.2,bridge=1.8):
    def cross(a,b): return a[0]*b[1]-a[1]*b[0]
    def deg():
        d={}
        for a,b in segs: d[a]=d.get(a,0)+1; d[b]=d.get(b,0)+1
        return d
    def dang():
        d=deg();out=[]
        for a,b in segs:
            if d[a]==1: out.append((a,nrm(sub(C[a],C[b]))))
            if d[b]==1: out.append((b,nrm(sub(C[b],C[a]))))
        return out
    def uniq(ss):
        seen=set();out=[]
        for a,b in ss:
            k=(min(a,b),max(a,b))
            if a!=b and k not in seen: seen.add(k);out.append((a,b))
        return out
    def merge(f,t):
        nonlocal segs
        segs=uniq([(t if a==f else a, t if b==f else b) for a,b in segs])
    segs=uniq(segs)
    ov=0.3
    for _ in range(400):
        ends=dang();cands=[]
        verts=set(x for e in segs for x in e)
        for i,(u,du) in enumerate(ends):
            pu=C[u]
            for j in range(i+1,len(ends)):
                v,dv=ends[j]
                if u==v or abs(cross(du,dv))<=0.3: continue
                pv=C[v];den=cross(du,dv)
                t=cross(sub(pv,pu),dv)/den; s_=cross(sub(pv,pu),du)/den
                if -ov<=t<=reach and -ov<=s_<=reach: cands.append((abs(t)+abs(s_),'corner',u,v,add(pu,mul(du,t))))
            for k in verts:
                if k==u: continue
                g=sub(C[k],pu);t=dot(g,du);perp=abs(cross(g,du))
                if -ov<=t<=reach and perp<=0.35: cands.append((abs(t)+perp,'vertex',u,k,None))
            for n,(a_,b_) in enumerate(segs):
                if u in (a_,b_): continue
                a=C[a_];e=sub(C[b_],a);den=cross(du,e)
                if abs(den)<1e-6: continue
                L=dist(a,C[b_])
                t=cross(sub(a,pu),e)/den; s_=cross(sub(a,pu),du)/den
                if -ov<=t<=reach and 0.15/L<=s_<=1-0.15/L: cands.append((abs(t),'wall',u,n,add(pu,mul(du,t))))
        if not cands: break
        cost,kind,u,x,pt=min(cands,key=lambda c:c[0])
        if kind=='corner': C[u]=pt;merge(x,u)
        elif kind=='vertex': merge(u,x)
        else:
            a_,b_=segs[x];C[u]=pt;segs[x]=(a_,u);segs.append((u,b_))
    ends=dang();br=set();bridges=[]
    for i in range(len(ends)):
        for j in range(i+1,len(ends)):
            (u,du),(v,dv)=ends[i],ends[j]
            if u in br or v in br or dot(du,dv)>=-0.95: continue
            g=sub(C[v],C[u]);al=dot(g,du);ac=abs(cross(g,du))
            if not(0.05<al<=bridge and ac<0.15): continue
            br|={u,v};segs.append((u,v));bridges.append((u,v))
    ch=True
    while ch:
        ch=False;d=deg();keep=[]
        for a,b in segs:
            if dist(C[a],C[b])<0.25 and (d[a]==1 or d[b]==1): ch=True;continue
            keep.append((a,b))
        segs=keep
    d=deg();loose=[k for k,v in d.items() if v==1]
    print('loose ends after closing',len(loose))
    return segs,bridges
def tidy(C,segs,tol=0.12,jt=0.2):
    # merge corners closer than tol
    par=list(range(len(C)))
    def f(i):
        while par[i]!=i: par[i]=par[par[i]];i=par[i]
        return i
    used=sorted(set(x for e in segs for x in e))
    for i in used:
        for j in used:
            if i<j and dist(C[i],C[j])<=tol:
                a,b=f(i),f(j)
                if a!=b: par[b]=a
    segs=[(f(a),f(b)) for a,b in segs]; segs=[x for x in segs if x[0]!=x[1]]
    def nloose(ss):
        d={}
        for a,b in ss: d[a]=d.get(a,0)+1; d[b]=d.get(b,0)+1
        return sum(1 for v in d.values() if v==1)
    print('tidy: after merge loose',nloose(segs))
    # split at T junctions and crossings until stable
    def cross(a,b): return a[0]*b[1]-a[1]*b[0]
    for _ in range(10):
        changed=False;out=[]
        used=sorted(set(x for e in segs for x in e))
        for idx,(a,b) in enumerate(segs):
            pa,pb=C[a],C[b];ln=dist(pa,pb);best=None
            for k in used:
                if k in(a,b):continue
                t=proj(C[k],pa,pb)
                if not(jt<t<ln-jt):continue
                on=add(pa,mul(nrm(sub(pb,pa)),t))
                if dist(C[k],on)>jt:continue
                if best is None or t<best[1]:best=(k,t)
            if best:
                k,t=best;C[k]=add(pa,mul(nrm(sub(pb,pa)),t));out+=[(a,k),(k,b)];changed=True
            else: out.append((a,b))
        segs=out
        print('tidy: after T pass loose',nloose(segs))
        if changed: continue
        # proper crossings
        found=None
        for i in range(len(segs)):
            for j in range(i+1,len(segs)):
                a,b=segs[i];c,d=segs[j]
                if len({a,b,c,d})<4:continue
                r=sub(C[b],C[a]);q=sub(C[d],C[c]);den=cross(r,q)
                if abs(den)<1e-9:continue
                t=cross(sub(C[c],C[a]),q)/den;u=cross(sub(C[c],C[a]),r)/den
                if 0.02<t<0.98 and 0.02<u<0.98: found=(i,j,add(C[a],mul(r,t)));break
            if found:break
        if not found:break
        i,j,x=found;C.append(x);k=len(C)-1
        a,b=segs[i];c,d=segs[j]
        segs=[s_ for n,s_ in enumerate(segs) if n not in(i,j)]+[(a,k),(k,b),(c,k),(k,d)]
    seen=set();res=[]
    for a,b in segs:
        key=(min(a,b),max(a,b))
        if key not in seen: seen.add(key);res.append((a,b))
    return res
if GAPS:
    segs,bridges=closegaps(C,segs)
    segs=tidy(C,segs)
    if '--plot' in sys.argv:
        import matplotlib; matplotlib.use('Agg'); import matplotlib.pyplot as plt
        fig,ax=plt.subplots(1,2,figsize=(16,7))
        for w in walls: ax[0].plot([w['a'][0],w['b'][0]],[w['a'][1],w['b'][1]],'k-')
        ax[0].set_title('broken input'); ax[0].invert_yaxis(); ax[0].set_aspect('equal')
        dd={}
        for a,b in segs: dd[a]=dd.get(a,0)+1; dd[b]=dd.get(b,0)+1
        for a,b in segs: ax[1].plot([C[a][0],C[b][0]],[C[a][1],C[b][1]],'r-' if (a,b) in bridges else 'k-',lw=1)
        for k,v in dd.items():
            ax[1].plot(C[k][0],C[k][1],'o',color='red' if v==1 else 'blue',ms=4)
        ax[1].set_title('after closing'); ax[1].invert_yaxis(); ax[1].set_aspect('equal')
        plt.savefig('/home/claude/check/plot.png',dpi=70)
    print('bridged doorways',len(bridges))
_d={}
for a,b in segs: _d[a]=_d.get(a,0)+1; _d[b]=_d.get(b,0)+1
print('DEBUG loose before E',sum(1 for v in _d.values() if v==1), 'segs',len(segs))
seen=set();E=[]
for a,b in segs:
    key=(min(a,b),max(a,b))
    if key in seen:continue
    seen.add(key);E.append(key)
print('corners',len(C),'walls',len(E))
# rotate about pivot then translate to min 0 (lengths unchanged; do it to compare with truth)
piv=mul(tuple(map(sum,zip(*[w['c'] for w in walls]))),1/len(walls))
cs,sn=math.cos(ang),math.sin(ang)
def rot(p):dd=sub(p,piv);return add(piv,(dd[0]*cs-dd[1]*sn,dd[0]*sn+dd[1]*cs))
used=set(x for e in E for x in e)
C=[rot(p) for p in C];objs=[dict(o,c=rot(o['c'])) for o in objs];secs=[dict(s,c=rot(s['c'])) for s in secs]
lo=(min(C[i][0] for i in used),min(C[i][1] for i in used))
C=[sub(p,lo) for p in C];objs=[dict(o,c=sub(o['c'],lo)) for o in objs];secs=[dict(s,c=sub(s['c'],lo)) for s in secs]
# faces
adj={}
for a,b in E: adj.setdefault(a,[]).append(b);adj.setdefault(b,[]).append(a)
for k in adj: o=C[k];adj[k].sort(key=lambda j:math.atan2(C[j][1]-o[1],C[j][0]-o[0]))
def nxt(u,v):
    l=adj[v];i=l.index(u);return l[(i-1)%len(l)]
usedE=set();faces=[]
for s in adj:
    for fst in adj[s]:
        if (s,fst) in usedE:continue
        ring=[];u,v=s,fst;closed=False
        for _ in range(len(C)+4):
            if (u,v) in usedE:break
            usedE.add((u,v));ring.append(u);w=nxt(u,v);u,v=v,w
            if u==s and v==fst:closed=True;break
        if closed and len(ring)>=3:
            poly=[C[i] for i in ring]
            if sarea(poly)>0.6:faces.append(poly)
print('rooms found',len(faces))
if '--plot2' in sys.argv:
    import matplotlib; matplotlib.use('Agg'); import matplotlib.pyplot as plt
    fig,ax=plt.subplots(figsize=(14,10))
    for poly in faces:
        ax.fill([p[0] for p in poly],[p[1] for p in poly],alpha=0.3)
    dd={}
    for a,b in E: dd[a]=dd.get(a,0)+1; dd[b]=dd.get(b,0)+1
    for a,b in E: ax.plot([C[a][0],C[b][0]],[C[a][1],C[b][1]],'k-',lw=1)
    for k,v in dd.items():
        ax.plot(C[k][0],C[k][1],'o',color={1:'red',2:'blue'}.get(v,'green'),ms=4)
        ax.annotate(str(k),C[k],fontsize=6)
    ax.invert_yaxis(); ax.set_aspect('equal'); plt.savefig('/home/claude/check/plot2.png',dpi=80)
truth=json.load(open(sys.argv[2]))['rooms']
tot=0
for poly in sorted(faces,key=lambda p:(round(min(q[1] for q in p),1),round(min(q[0] for q in p),1))):
    a=abs(sarea(poly));tot+=a;e=extents(poly)
    sec=next((s['l'] for s in secs if contains(poly,s['c'])),None)
    ins=[o['cat'] for o in objs if contains(poly,o['c'])]
    x0=min(q[0] for q in poly);y0=min(q[1] for q in poly)
    m=min(truth,key=lambda t:abs(t['x0']-x0)+abs(t['y0']-y0))
    err=max(abs(e[0]-max(m['width'],m['depth']))/max(m['width'],m['depth']),abs(e[1]-min(m['width'],m['depth']))/min(m['width'],m['depth']))
    print(f"{m['id']:8} got {e[0]:.2f} x {e[1]:.2f} = {a:6.2f} m2 | truth {max(m['width'],m['depth']):.2f} x {min(m['width'],m['depth']):.2f} = {m['area']:6.2f} | err {err*100:4.1f}% | corners {len(poly)} | {sec} {ins}")
print('total',round(tot,1),'truth',json.load(open(sys.argv[2]))['totalArea'])
