# Mirrors three pure pieces of Core/ScanCleanup.swift and PlanEditing.squareJoinCost, to check the logic off the phone.
import math
def sub(a,b):return(a[0]-b[0],a[1]-b[1])
def add(a,b):return(a[0]+b[0],a[1]+b[1])
def mul(a,s):return(a[0]*s,a[1]*s)
def dot(a,b):return a[0]*b[0]+a[1]*b[1]
def cross(a,b):return a[0]*b[1]-a[1]*b[0]
def L(a):return math.hypot(*a)
def nrm(a):l=L(a);return (a[0]/l,a[1]/l)
def turn(p,a):c,s=math.cos(a),math.sin(a);return (p[0]*c-p[1]*s,p[0]*s+p[1]*c)

def square_join_cost(ep,ed,op,od,corner=3.0,straight=6.0):
    gap=sub(op,ep);d=L(gap)
    if d<0.02:return 0
    cr=cross(ed,od);dt=dot(ed,od)
    if dt<-0.996:
        along=dot(gap,ed);across=abs(cross(gap,ed))
        return along if (along>0 and along<=straight and across<=0.2) else None
    if dt>0.996:
        along=abs(dot(gap,ed));across=abs(cross(gap,ed))
        return across+along if (across>0.3 and across<=straight and along<=corner) else None
    if abs(cr)>0.978:
        t=cross(gap,od)/cr;s=cross(gap,ed)/cr
        if t>=-0.3 and s>=-0.3 and t<=corner and s<=corner:return abs(t)+abs(s)
    return None

# 1. two loose ends 8 m apart diagonally are not joined
assert square_join_cost((0,0),(1,0),(6,5.3),(0,1)) is None
assert square_join_cost((0,0),nrm((1,1)),(5.6,5.6),nrm((-1,-1))) is None   # facing, but 7.9 m apart
assert square_join_cost((0,0),(1,0),(5.6,5.6),(-1,0)) is None             # parallel, offset
# a missed 4 m stretch of one wall is joined; a 2 m square corner is joined
assert abs(square_join_cost((0,0),(1,0),(4,0.05),(-1,0))-4)<1e-9
assert abs(square_join_cost((0,0),(1,0),(2,-2),(0,1))-4)<1e-9
assert abs(square_join_cost((7,0),(1,0),(6.5,3),(1,0))-3.5)<1e-9   # a room missing its end wall, one side 0.5 m short
assert square_join_cost((7,0),(1,0),(2,3),(1,0)) is None            # 5 m short: not guessed
print('square joins ok')

def dominant(walls):
    sx=sy=0
    for w in walls:
        a=math.atan2(w['ax'][1],w['ax'][0]);sx+=math.cos(4*a)*w['w'];sy+=math.sin(4*a)*w['w']
    return math.atan2(sy,sx)/4
def snap(walls,dom,tol=math.radians(7)):
    q=math.pi/2;n=0
    for w in walls:
        a=math.atan2(w['ax'][1],w['ax'][0]);k=round((a-dom)/q);diff=(a-dom)-k*q
        if abs(diff)<=tol and abs(diff)>1e-4:
            t=dom+k*q;w['ax']=(math.cos(t),math.sin(t));n+=1
    return n
def wall(a,b):
    return dict(c=mul(add(a,b),0.5),ax=nrm(sub(b,a)),w=L(sub(b,a)))
# 2. a rectangle with one side 4 degrees out is squared
s=math.radians(4)
r=[wall((0,0),(6,0)),wall((6,0),(6,4)),wall((6,4),(0,4)),wall((0,4),add((0,4),mul((math.sin(s),-math.cos(s)),4)))]
dom=dominant(r);n=snap(r,dom)
for w in r:
    a=math.atan2(w['ax'][1],w['ax'][0])-dom
    assert abs(a-round(a/(math.pi/2))*(math.pi/2))<1e-9
assert n>=1 and abs(math.degrees(dom))<1.5
print('skewed rectangle squared, turned walls',n)

def crosses(p,c,b):
    # piece wall (centre c, axis p.ax, width p.w) properly crossing base wall b, away from both walls' ends
    r=mul(p['ax'],p['w']);q=mul(b['ax'],b['w']);pa=sub(c,mul(r,0.5));ba=sub(b['c'],mul(q,0.5))
    den=cross(r,q)
    if abs(den)<1e-9:return False
    w=sub(ba,pa);t=cross(w,q)/den;u=cross(w,r)/den
    return t*p['w']>0.4 and (1-t)*p['w']>0.4 and u*b['w']>0.4 and (1-u)*b['w']>0.4
def fit(piece,base):
    turnby=dominant(base)-dominant(piece);total=sum(w['w'] for w in piece);cands=[]
    ends=[add(b['c'],mul(b['ax'],k*b['w']/2)) for b in base for k in (-1,1)]
    lo=(min(e[0] for e in ends),min(e[1] for e in ends));hi=(max(e[0] for e in ends),max(e[1] for e in ends))
    for qn in range(4):
        ang=turnby+qn*math.pi/2
        T=[dict(c=turn(w['c'],ang),ax=turn(w['ax'],ang),w=w['w']) for w in piece]
        shifts=[]
        for p in sorted(T,key=lambda w:-w['w'])[:12]:
            for b in base:
                if abs(cross(p['ax'],b['ax']))<0.09 and abs(p['w']-b['w'])<=max(0.3,0.15*b['w']):shifts.append(sub(b['c'],p['c']))
        for sh in shifts:
            m=f1=f2=0;ref=T[0]['ax'];bad=0;inside=0
            for p in T:
                c=add(p['c'],sh);top=0
                for b in base:
                    if abs(cross(p['ax'],b['ax']))>=0.09:
                        if crosses(p,c,b):bad+=1
                        continue
                    d=sub(c,b['c'])
                    if abs(cross(d,b['ax']))>0.15:continue
                    ov=min(p['w'],b['w'],(p['w']+b['w'])/2-abs(dot(d,b['ax'])))
                    top=max(top,ov)
                if top<=0.3:
                    # a wall of the piece sitting unmatched in the middle of what the base already scanned is a sign of a wrong placement
                    if lo[0]+0.5<c[0]<hi[0]-0.5 and lo[1]+0.5<c[1]<hi[1]-0.5:inside+=p['w']
                    continue
                m+=top
                if abs(cross(p['ax'],ref))<0.5:f1+=top
                else:f2+=top
            if f1>=0.8 and f2>=0.8:cands.append((m-2.0*bad-inside,ang,sh,m))
    if not cands:return None
    cands.sort(key=lambda c:-c[0]);best=cands[0]
    if best[0]<max(2.5,total*0.2):return None
    # another, different placement that scores nearly as well means the fit can't be trusted
    for c in cands[1:]:
        same=abs(math.remainder(c[1]-best[1],2*math.pi))<0.05 and L(sub(c[2],best[2]))<0.5
        if not same:
            if c[0]>best[0]*0.85:return None
            break
    return (best[1],best[2],best[3],True)
# 3. a second stretch, turned 37 degrees and moved, is fitted back by the walls it shares
base=[wall((0,0),(8,0)),wall((8,0),(8,5)),wall((8,5),(3,5)),wall((3,5),(3,5.9)),wall((3,5.9),(0,5.9)),wall((0,5.9),(0,0)),wall((5,0),(5,3.1)),wall((5,3.1),(6.2,3.1))]
true=[wall((5,0),(5,3.1)),wall((5,3.1),(6.2,3.1)),wall((5,0),(8,0)),wall((8,0),(8,5)),wall((8,0),(12,0)),wall((12,0),(12,5)),wall((12,5),(8,5))]
ang0=math.radians(37);off=(3.2,-1.7)
piece=[dict(c=turn(sub(w['c'],off),-ang0),ax=turn(w['ax'],-ang0),w=w['w']) for w in true]
f=fit(piece,base)
assert f is not None
for w,t in zip(piece,true):
    c=add(turn(w['c'],f[0]),f[1])
    assert L(sub(c,t['c']))<0.02,(c,t['c'])
print('second stretch fitted back: turned %.1f deg, matched %.1f m'%(math.degrees(f[0])%360,f[2]))
# a stretch that shares nothing is not placed
lonely=[wall((40,40),(43,40)),wall((43,40),(43,42.2)),wall((43,42.2),(40,42.2))]
assert fit([dict(c=turn(w['c'],0.3),ax=turn(w['ax'],0.3),w=w['w']) for w in lonely],[wall((0,0),(9,0)),wall((9,0),(9,7))]) is None
print('unrelated stretch left loose')
