import math, sys, urllib.request, io
from PIL import Image, ImageDraw
def make(lat, lon, name, z=19, r=1):
    n=2**z; fx=(lon+180)/360*n; la=math.radians(lat); fy=(1-math.log(math.tan(la)+1/math.cos(la))/math.pi)/2*n
    tx,ty=int(fx),int(fy); W=(2*r+1)*256; im=Image.new('RGB',(W,W))
    for dx in range(-r,r+1):
        for dy in range(-r,r+1):
            u=f'https://ags.cuzk.gov.cz/arcgis1/rest/services/ORTOFOTO_WM/MapServer/tile/{z}/{ty+dy}/{tx+dx}'
            try: im.paste(Image.open(io.BytesIO(urllib.request.urlopen(u,timeout=15).read())).convert('RGB'),((dx+r)*256,(dy+r)*256))
            except Exception as e: print('err',e)
    mpp=156543.03392*math.cos(la)/n
    # ořez na 120 x 120 m kolem bodu
    cx=(fx-tx+r)*256; cy=(fy-ty+r)*256; half=60/mpp
    im=im.crop((int(cx-half),int(cy-half),int(cx+half),int(cy+half)))
    d=ImageDraw.Draw(im,'RGBA'); step=5/mpp; Wc=im.size[0]
    k=0; x=0.0
    while x<Wc:
        d.line([(x,0),(x,Wc)],fill=(255,255,0,90 if k%2 else 150),width=1); d.line([(0,x),(Wc,x)],fill=(255,255,0,90 if k%2 else 150),width=1); x+=step; k+=1
    c=Wc/2; d.ellipse([c-5,c-5,c+5,c+5],outline=(255,0,0),width=2)
    d.text((4,4),'mrizka 5 m, vyrez 120x120 m',fill=(255,255,255))
    im.save(f'{name}.jpg',quality=80)
make(float(sys.argv[1]), float(sys.argv[2]), sys.argv[3])
