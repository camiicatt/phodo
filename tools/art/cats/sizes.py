# Side-by-side check: the icon big and at phone sizes, plus the sitting cat. -> icon-sizes.png
import os
from PIL import Image
H=os.path.dirname(os.path.abspath(__file__)); A=H+'/../../../phodo/Assets.xcassets/'
im=Image.open(A+'AppIcon.appiconset/icon-1024.png'); o=Image.new('RGB',(1500,620),'white')
o.paste(im.resize((600,600),Image.LANCZOS),(10,10))
for y,n in ((10,180),(210,120),(350,60)): o.paste(im.resize((n,n),Image.LANCZOS),(640,y))
l=Image.open(A+'CatLoaf.imageset/cat.png'); o.paste(l,(860,60),l); o.save(H+'/icon-sizes.png')
