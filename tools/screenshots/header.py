# App Store header: a 12 second loop and its first frame as the still banner.
#   python3 tools/screenshots/header.py still   -> docs/app-store/header/header.png
#   python3 tools/screenshots/header.py video   -> docs/app-store/header/header.mp4
# Apple: 3840x1646, 5-30s, muted, loops. Words and cat stay in the middle 1646x661 (never cropped).
import math, os, subprocess, sys
from multiprocessing import Pool
from PIL import Image, ImageDraw, ImageFilter, ImageFont
R=os.path.dirname(os.path.abspath(__file__))+'/../../'; A=R+'phodo/Assets.xcassets/'; OUT=R+'docs/app-store/header/'
W,H,FPS,SECS=3840,1646,30,12
BG=(220,213,245); INK=(28,26,39); SOFT=(74,67,97); CARD=(242,240,252)

def font(px,weight):
    f=ImageFont.truetype('/System/Library/Fonts/SFNS.ttf',px); v=[]
    for a in f.get_variation_axes():
        n=a['name'].decode() if isinstance(a['name'],bytes) else a['name']
        v.append(weight if 'eight' in n else a['maximum'] if 'ptical' in n else a['default'])
    f.set_variation_by_axes(v); return f

PICS=[('IntroCoffee','slow morning'),('IntroSunset','last swim'),('IntroFriends','us ✌︎'),
      ('IntroCafe','coffee run'),('IntroGlass','look up'),('IntroFood','worth the line')]
# where each photo lives: x, y, lean, lean after a swap (three on each side)
SPOTS=[(262,452,-7,5),(800,410,5,-4),(520,1212,3,-6),(3040,410,-4,6),(3578,452,7,-5),(3320,1212,-5,4)]
CW,PAD=560,60

def polaroid(asset,caption):
    m=30; p=CW-2*m; h=m+p+118; S=Image.new('RGBA',(CW+2*PAD,h+2*PAD),INK+(0,))
    sh=Image.new('L',S.size,0); ImageDraw.Draw(sh).rounded_rectangle((PAD,PAD+16,PAD+CW,PAD+16+h),14,fill=60)
    S.putalpha(sh.filter(ImageFilter.GaussianBlur(18)))
    k=3; c=Image.new('RGBA',(CW*k,h*k),INK+(0,)); d=ImageDraw.Draw(c)
    d.rounded_rectangle((0,0,CW*k-1,h*k-1),14*k,fill=CARD+(255,),outline=INK+(255,),width=5*k)
    c=c.resize((CW,h),Image.LANCZOS)
    c.paste(Image.open(f'{A}{asset}.imageset/photo.jpg').convert('RGB').resize((p,p),Image.LANCZOS),(m,m))
    d=ImageDraw.Draw(c); d.rectangle((m-2,m-2,m+p+1,m+p+1),outline=INK+(255,),width=4)
    words=caption.replace(' ✌︎',''); d.text((m+4,m+p+56),words,font=font(46,600),fill=INK+(255,),anchor='lm')
    S.alpha_composite(c,(PAD,PAD))
    t=Image.new('RGBA',(190,54),(141,128,196,185)); d=ImageDraw.Draw(t)
    for x in range(12,190,22): d.line((x,0,x,54),fill=(196,186,232,185),width=6)
    t=t.rotate(4,expand=True,resample=Image.BICUBIC); S.alpha_composite(t,((S.width-t.width)//2,PAD-t.height//2))
    return S

def place(page,s,cx,cy,deg=0,sx=1,sy=None,alpha=1):
    """Draw a sprite centered at a fractional position, so slow drifts don't jitter."""
    sy=sx if sy is None else sy
    if alpha<=0 or sx<=0: return
    r=int(math.hypot(s.width*sx,s.height*sy)/2)+4; ox,oy=math.floor(cx)-r,math.floor(cy)-r
    if ox>W or oy>H or ox+2*r<0 or oy+2*r<0: return
    a=math.radians(deg); c,n=math.cos(a),math.sin(a); dx,dy=ox-cx,oy-cy
    t=s.transform((2*r,2*r),Image.AFFINE,(c/sx,n/sx,(c*dx+n*dy)/sx+s.width/2,-n/sy,c/sy,(-n*dx+c*dy)/sy+s.height/2),Image.BICUBIC)
    if alpha<1: t.putalpha(t.getchannel('A').point(lambda v:int(v*alpha)))
    page.paste(t,(ox,oy),t)

def setup():
    global CARDS,CAT,BASE,Z
    CARDS=[polaroid(*p) for p in PICS]
    m=Image.open(A+'CatLoaf.imageset/cat.png').getchannel('A'); w=400; m=m.resize((w,round(m.height*w/m.width)),Image.LANCZOS)
    CAT=Image.new('RGBA',m.size,INK+(0,)); CAT.putalpha(m)
    BASE=Image.new('RGB',(W,H),BG); d=ImageDraw.Draw(BASE)
    d.text((W/2,1000),'one pic a day',font=font(236,860),fill=INK,anchor='ms')
    d.text((W/2,1118),'just for your people',font=font(92,520),fill=SOFT,anchor='ms')
    Z=[]
    for px in (46,60,76):
        z=Image.new('RGBA',(110,110),INK+(0,)); ImageDraw.Draw(z).text((55,55),'z',font=font(px,760),fill=INK+(255,),anchor='mm'); Z.append(z)

# pairs of photos trade places across the page: left one <-> right one, so nothing shows up twice
SWAPS=[(1.2,0),(3.0,1),(4.8,2),(6.6,0),(8.4,1),(10.2,2)]
ease_in=lambda x:x*x
def pop(x): c=1.25; return 1+(c+1)*(x-1)**3+c*(x-1)**2      # lands with a tiny bounce

def frame(i):
    t=i/FPS; page=BASE.copy(); tau=2*math.pi*t/SECS; flying=[]
    for k,(x,y,lean,lean2) in enumerate(SPOTS):
        x+=7*math.sin(tau*2+k*1.7); y+=9*math.sin(tau*3+k*2.3); sway=.7*math.sin(tau*2+k*1.1)
        late=.18 if k>=3 else 0; state=0; done=False
        for s,(start,pair) in enumerate(SWAPS):
            if pair!=k%3: continue
            u=t-start-late
            if u<0: break
            now,then=(k,(k+3)%6) if state%2==0 else ((k+3)%6,k); la,lb=(lean,lean2) if state%2==0 else (lean2,lean)
            if u<1.25:
                if u<.8:                                       # the old one gets tossed off its side
                    e=ease_in(u/.8); side=-1 if k<3 else 1; up=1 if y>H/2 else -1
                    flying.append((CARDS[now],x+side*1250*e,y+up*330*e,la+sway+side*26*e))
                if u>.4:                                       # the new one pops into its place
                    e=(u-.4)/.85; place(page,CARDS[then],x,y,lb+sway,.72+.28*pop(e),alpha=min(1,e*3.5))
                done=True; break
            state+=1
        if not done: place(page,CARDS[k if state%2==0 else (k+3)%6],x,y,(lean if state%2==0 else lean2)+sway)
    for s,x,y,a in flying: place(page,s,x,y,a)
    b=1+.022*(1-math.cos(tau*4))/2; foot=788                   # the cat breathes in and out, feet still
    place(page,CAT,W/2,foot-CAT.height*b/2,0,1,b)
    for n in range(3):                                         # z z z
        p=(t/3+n/3)%1; place(page,Z[n],W/2+80+p*170,foot-CAT.height+6-p*190,8*math.sin(p*6),.75+.35*p,alpha=math.sin(math.pi*p)*.9)
    return page

def raw(i): return frame(i).tobytes()
if __name__=='__main__':
    os.makedirs(OUT,exist_ok=True)
    if sys.argv[1]=='still': setup(); frame(0).save(OUT+'header.png')
    elif sys.argv[1]=='peek':
        setup()
        for t in sys.argv[2:]: frame(round(float(t)*FPS)).resize((1280,549)).save(f'{R}build/shots/h{t}.png')
    else:
        ff=subprocess.Popen(['ffmpeg','-y','-loglevel','error','-f','rawvideo','-pix_fmt','rgb24','-s',f'{W}x{H}','-r',str(FPS),'-i','-',
            '-vf','scale=out_color_matrix=bt709:out_range=tv,format=yuv420p','-c:v','libx264','-preset','fast','-crf','16','-profile:v','high',
            '-color_primaries','bt709','-color_trc','bt709','-colorspace','bt709','-movflags','+faststart',OUT+'header.mp4'],stdin=subprocess.PIPE)
        with Pool(6,initializer=setup) as p:
            for f in p.imap(raw,range(FPS*SECS)): ff.stdin.write(f)
        ff.stdin.close(); sys.exit(ff.wait())
