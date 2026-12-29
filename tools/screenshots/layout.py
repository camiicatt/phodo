# App Store screenshots: a short line on top, the real screen taped on underneath.
#   python3 tools/screenshots/layout.py iphone ipad   -> docs/app-store/<device>/1-feed.png ...
import os, sys
from PIL import Image, ImageDraw, ImageFont
R=os.path.dirname(os.path.abspath(__file__))+'/../../'
INK='#1C1A27'; SOFT='#4A4361'
PAGES=[('feed','just for\nyour people','#DCD5F5'),
       ('today','one pic a day.\nthat\'s it.','#CFC5F0'),
       ('recap','your week\non replay','#E8E4FA'),
       ('scrapbooks','make a\nscrapbook','#CFC5F0'),
       ('profile','a diary of the\nlittle stuff','#DCD5F5')]
SIZE={'iphone':(1320,2868),'ipad':(2064,2752)}

def font(px):
    f=ImageFont.truetype('/System/Library/Fonts/SFNS.ttf',px)
    axes=f.get_variation_axes(); vals=[a['default'] for a in axes]
    for i,a in enumerate(axes):
        n=a['name'].decode() if isinstance(a['name'],bytes) else a['name']
        if 'eight' in n: vals[i]=min(860,a['maximum'])
        if 'ptical' in n: vals[i]=a['maximum']
    f.set_variation_by_axes(vals); return f

def tape(w,h,angle):
    t=Image.new('RGBA',(w,h),(141,128,196,150)); d=ImageDraw.Draw(t); s=h//6
    for x in (0,w):                                   # torn, zigzag ends
        for y in range(0,h,s): d.polygon([(x,y),(x+(s*.6 if x==0 else -s*.6),y+s/2),(x,y+s)],fill=(0,0,0,0))
    return t.rotate(angle,expand=True,resample=Image.BICUBIC)

def make(dev,n,name,title,bg):
    W,H=SIZE[dev]; phone=dev=='iphone'
    page=Image.new('RGB',(W,H),bg); d=ImageDraw.Draw(page)
    px=150 if phone else 170; f=font(px); top=130 if phone else 110; lh=round(px*1.02)
    for i,line in enumerate(title.split('\n')): d.text((W/2,top+i*lh),line,font=f,fill=INK,anchor='ma')
    shot=Image.open(f'{R}build/shots/{dev}-{name}.png').convert('RGB'); assert shot.size==(W,H),(shot.size,(W,H))
    y=top+2*lh+(90 if phone else 80); bottom=70 if phone else 80
    h=H-y-bottom; w=round(h*W/H); shot=shot.resize((w,h),Image.LANCZOS)
    x=(W-w)//2; r=round(w*(.13 if phone else .035)); b=10 if phone else 12
    S=3; m=Image.new('L',(w*S,h*S),0); ImageDraw.Draw(m).rounded_rectangle((0,0,w*S-1,h*S-1),r*S,fill=255); m=m.resize((w,h),Image.LANCZOS)
    o=Image.new('L',((w+2*b)*S,(h+2*b)*S),0); ImageDraw.Draw(o).rounded_rectangle((0,0,(w+2*b)*S-1,(h+2*b)*S-1),(r+b)*S,fill=255); o=o.resize((w+2*b,h+2*b),Image.LANCZOS)
    page.paste(Image.new('RGB',o.size,INK),(x-b,y-b),o); page.paste(shot,(x,y),m)
    t=tape(300 if phone else 340,84 if phone else 92,-3 if n%2 else 4); page.paste(t,((W-t.width)//2,y-b-t.height//2),t)
    out=f'{R}docs/app-store/{dev}'; os.makedirs(out,exist_ok=True); page.save(f'{out}/{n}-{name}.png')   # RGB: Apple refuses see-through images
    return page

for dev in sys.argv[1:]:
    pages=PAGES if dev=='iphone' else PAGES[:3]      # scrapbooks and profile look empty on an iPad
    ims=[make(dev,i+1,*p) for i,p in enumerate(pages)]
    w=400; h=round(w*ims[0].height/ims[0].width); s=Image.new('RGB',((w+16)*len(ims),h),'white')
    for i,m in enumerate(ims): s.paste(m.resize((w,h),Image.LANCZOS),(i*(w+16),0))
    s.save(f'{R}build/shots/{dev}-all.png')
