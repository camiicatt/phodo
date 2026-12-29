# phodo's own cats, drawn from scratch as strokes with a wobbly marker line.
# Run: python3 tools/art/cats/make.py  -> app icon, site icon, in-app line art, and preview.png
# Needs rsvg-convert (brew install librsvg) and Pillow.
import io, json, os, subprocess
from PIL import Image, ImageOps
F='<filter id="w" x="-10%" y="-10%" width="120%" height="120%"><feTurbulence type="fractalNoise" baseFrequency="0.014" numOctaves="2" seed="{s}" result="n"/><feDisplacementMap in="SourceGraphic" in2="n" scale="16" xChannelSelector="R" yChannelSelector="G"/></filter>'
BG='#DCD5F5'
def ear(x,y,dx,dy):
    """The line inside an ear: thin at the tip, fuller toward the head."""
    return f'<path d="M{x-1} {y} L{x+1} {y} L{x+dx+4} {y+dy-4} Q{x+dx} {y+dy+3} {x+dx-4} {y+dy-4} Z" fill="#1C1A27" stroke-width="12"/>'

def face(x,y,k=1,r=0):
    return f'''<g transform="translate({x} {y}) rotate({r}) scale({k})"><path d="M-92 -4 q27 26 54 0 M38 -4 q27 26 54 0"/><path d="M-15 21 C-15 12 15 12 15 21 C15 29 6 35 0 35 C-6 35 -15 29 -15 21 Z" fill="#1C1A27" stroke-width="6"/><path d="M-38 48 C-34 68 -4 68 0 46 C4 68 34 68 38 48" stroke-width="15"/></g>'''

cats={
'loaf':(3,f'''
<path d="M516 470 C630 392 765 420 822 520 C868 604 858 712 806 738 L300 738 C246 734 240 668 282 592"/>
<g transform="translate(408 640) scale(0.89) translate(-408 -640)" stroke-width="22.5"><path fill="{BG}" d="M246 520 C234 455 250 415 268 392 C262 350 268 312 282 282 C314 296 342 318 362 344 C392 337 424 337 452 344 C474 318 502 296 534 282 C548 312 552 350 548 392 C566 415 580 455 568 520 C554 598 480 628 408 628 C334 628 260 598 246 520 Z"/>
{ear(292,322,12,42)}{ear(522,322,-12,42)}
<path d="M212 520 l-52 -10 M214 552 l-50 10 M602 520 l52 -10 M600 552 l50 10"/></g>
{face(408,512,1.04)}
<path d="M770 556 C700 540 664 600 700 670"/>
<path fill="{BG}" d="M852 624 C834 678 770 666 710 670 C650 676 614 684 580 660 C552 642 524 662 536 692 C552 728 606 738 660 738 L806 738 C846 720 856 676 852 624 Z"/>
<path fill="{BG}" d="M306 740 C296 684 392 684 384 740 Z M390 740 C382 684 478 684 468 740 Z"/>'''),
'donut':(8,f'''
<path d="M262 372 C308 284 396 230 500 226 C710 220 826 380 806 556 C790 716 660 800 520 800 C440 800 372 786 330 756"/>
<path d="M704 470 C730 586 660 684 546 696 C506 699 474 694 450 686"/>
<path d="M330 756 C300 742 306 694 346 698 C390 712 440 716 480 714"/>
<g transform="rotate(-14 390 560)"><path fill="{BG}" d="M246 560 C238 505 250 470 264 450 C256 412 260 374 272 346 C304 360 330 380 348 404 C376 398 404 398 432 404 C450 380 476 360 508 346 C520 374 524 412 516 450 C530 470 542 505 534 560 C520 636 456 660 390 660 C324 660 260 636 246 560 Z"/>
{ear(284,384,10,38)}{ear(496,384,-10,38)}{face(390,545)}<path d="M216 566 l-44 -4 M222 596 l-42 14 M566 566 l44 -4 M560 596 l42 14"/></g>'''),
}

ROOT=os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)),'../../..'))
ASSETS=ROOT+'/phodo/Assets.xcassets/'

def render(name, stroke, bg='#FFFFFF', px=2000):
    s,body=cats[name]
    svg=(f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1000 1000"><defs>{F.format(s=s)}</defs>'
         f'<rect width="1000" height="1000" fill="{bg}"/><g filter="url(#w)" fill="none" stroke="#1C1A27" stroke-width="{stroke}" '
         f'stroke-linecap="round" stroke-linejoin="round">{body.replace(BG,bg)}</g></svg>')
    out=subprocess.run(['rsvg-convert','-w',str(px)],input=svg.encode(),capture_output=True,check=True).stdout
    return Image.open(io.BytesIO(out)).convert('RGB')

def ink(im):
    """How dark each pixel is: white paper -> 0, ink -> 255. Cropped to the drawing."""
    a=ImageOps.invert(im.convert('L')); lo,hi=a.getextrema()
    a=a.point(lambda v: min(255,int(v*255/hi)))
    return a.crop(a.point(lambda v: 255 if v>40 else 0).getbbox())

def icon(name, stroke, fill):
    """1024 icon: ink on lavender, the drawing `fill` of the width, no transparency (Apple's rule)."""
    a=ink(render(name,stroke)); k=1024*fill/max(a.size)
    a=a.resize((round(a.width*k),round(a.height*k)),Image.LANCZOS)
    im=Image.new('RGB',(1024,1024),BG)
    im.paste(Image.new('RGB',a.size,'#1C1A27'),((1024-a.width)//2,(1024-a.height)//2),a)
    return im

def lines(name, asset, stroke):
    """Just the lines on a see-through background, so the theme can color them."""
    a=ink(render(name,stroke))
    k=600/max(a.size); a=a.resize((round(a.width*k),round(a.height*k)),Image.LANCZOS)
    im=Image.new('RGBA',a.size,(0,0,0,0)); im.putalpha(a)
    d=ASSETS+asset+'.imageset'; os.makedirs(d,exist_ok=True)
    f={'CatLines':'cat-lines.png'}.get(asset,'cat.png'); im.save(d+'/'+f,optimize=True)
    json.dump({"images":[{"filename":f,"idiom":"universal"}],"info":{"author":"xcode","version":1},
               "properties":{"template-rendering-intent":"template"}},open(d+'/Contents.json','w'),indent=2)
    return im

app=icon('donut',26,0.72)
app.save(ASSETS+'AppIcon.appiconset/icon-1024.png',optimize=True)
app.resize((256,256),Image.LANCZOS).save(ROOT+'/site/icon.png',optimize=True)
art=[lines('donut','CatLines',20),lines('loaf','CatLoaf',20)]

sheet=Image.new('RGB',(1330,440),'white'); sheet.paste(app.resize((400,400),Image.LANCZOS),(20,20)); sheet.paste(app.resize((60,60),Image.LANCZOS),(440,20))
for i,im in enumerate(art):
    t=im.copy(); t.thumbnail((360,360)); sheet.paste(t,(540+i*385,40),t)
sheet.save(os.path.join(os.path.dirname(os.path.abspath(__file__)),'preview.png'))
