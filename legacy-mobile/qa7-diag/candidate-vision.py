"""QA7 single-frame observations. Logical points reflect the stretched 1280x720 game."""
import csv,io,re,subprocess,zipfile,xml.etree.ElementTree as ET
from PIL import Image,ImageOps,ImageChops
import numpy as np
from scipy.signal import fftconvolve
def view(im): return im.convert('RGB').resize((1280,720),Image.Resampling.BILINEAR)
def visible(im):
    a=np.asarray(view(im).resize((160,90))).max(axis=2)
    return (a>35).mean()>.025 and np.percentile(a,98)-int(np.percentile(a,5))>35
def label_centers(data):
    lines={}
    for row in csv.DictReader(io.StringIO(data),delimiter='\t'):
        try:
            word=re.sub('[^a-z0-9]','',row['text'].lower())
            if not word or float(row['conf'])<25:continue
            x,y,w,h=[int(row[k]) for k in ('left','top','width','height')]
            lines.setdefault(tuple(row[k] for k in ('block_num','par_num','line_num')),[]).append((word,x,y,w,h))
        except (KeyError,TypeError,ValueError):continue
    out={}
    for line in lines.values():
        for start in range(len(line)):
            for end in range(start+1,min(start+3,len(line))+1):
                seg=line[start:end];word=''.join(x[0] for x in seg)
                if word not in ('storymode','freeplay','enable','disable'):continue
                x0=min(x[1] for x in seg);x1=max(x[1]+x[3] for x in seg)
                y0=min(x[2] for x in seg);y1=max(x[2]+x[4] for x in seg)
                out.setdefault(word,[]).append(((x0+x1)//2,(y0+y1)//2))
    return out
def main_rows(im):
    n=view(im)
    if not visible(n):return {}
    # A tightly scoped row crop for this pinned fullscreen 1280x720 layout.
    rows={'storymode':(608,380,815,430),'freeplay':(608,451,815,505)}
    result={}
    for expected, rect in rows.items():
        g=ImageOps.autocontrast(n.crop(rect).convert('L')).resize((620,150),Image.Resampling.LANCZOS)
        data=io.BytesIO();g.save(data,format='PNG')
        raw=subprocess.run(['tesseract','stdin','stdout','--psm','7','-l','eng'],
            input=data.getvalue(),stdout=subprocess.PIPE,stderr=subprocess.DEVNULL,timeout=4)
        seen=re.sub('[^a-z]','',raw.stdout.decode(errors='replace').lower())
        if raw.returncode or seen!=expected:return {}
        x0,y0,x1,y1=rect
        result[expected]=((x0+x1)//2,(y0+y1)//2)
    return result

def labels(im,kind):
    if kind=='main':
        scoped=main_rows(im)
        if scoped:return scoped
    n=view(im);crop=(260,300,1040,680) if kind=='main' else (140,200,1140,505)
    region=n.crop(crop).resize(((crop[2]-crop[0])*2,(crop[3]-crop[1])*2))
    data=io.BytesIO();ImageOps.autocontrast(region.convert('L')).save(data,format='PNG')
    r=subprocess.run(['tesseract','stdin','stdout','--psm','11','-l','eng','tsv'],input=data.getvalue(),stdout=subprocess.PIPE,stderr=subprocess.DEVNULL,timeout=6)
    if r.returncode: return {}
    words=label_centers(r.stdout.decode(errors='replace'))
    observed={k:[(crop[0]+x//2,crop[1]+y//2) for x,y in v] for k,v in words.items()}
    keys=('storymode','freeplay') if kind=='main' else ('enable','disable')
    if not all(len(observed.get(k,[]))==1 for k in keys):return {}
    p,q=(observed[k][0] for k in keys)
    if not (24<q[1]-p[1]<125 and abs(q[0]-p[0])<220):return {}
    return {keys[0]:p,keys[1]:q}
def ship_atlas(apk):
    with zipfile.ZipFile(apk) as z:
        matches=[k for k in z.namelist() if k.lower().endswith('/images/menu/story/ship.xml')]
        if len(matches)!=1:raise ValueError('expected unique original ship atlas in exact APK')
        key=matches[0];xml=ET.fromstring(z.read(key));node=next(s for s in xml.findall('SubTexture') if s.attrib['name']=='right0000')
        png=Image.open(io.BytesIO(z.read(key[:-3]+'png'))).convert('RGBA')
    x,y,w,h=map(int,[node.attrib[n] for n in ('x','y','width','height')]);frame=png.crop((x,y,x+w,y+h))
    # Right-facing atlas entry is rotated. Test both orientations; both match the same physical center.
    variants=[frame.transpose(Image.Transpose.ROTATE_90),frame.transpose(Image.Transpose.ROTATE_270)] if node.attrib.get('rotated')=='true' else [frame]
    return [Image.alpha_composite(Image.new('RGBA',v.size,(0,0,0,255)),v).convert('L') for v in variants]
def ship_point(im,templates):
    a=np.asarray(view(im)); ox,oy=130,255;roi=(a[oy:655,ox:1150].min(axis=2)>154).astype(np.float32)
    sums=np.pad(roi,((1,0),(1,0))).cumsum(0).cumsum(1)
    best=[]
    for scale in (.38,.42,.46):
        for templ in templates:
            w,h=max(2,round(templ.width*scale)),max(2,round(templ.height*scale))
            t=(np.asarray(templ.resize((w,h),Image.Resampling.BILINEAR))>140).astype(np.float32)
            dots=t.sum()
            if dots<10:continue
            count=sums[h:,w:]-sums[:-h,w:]-sums[h:,:-w]+sums[:-h,:-w]
            hits=fftconvolve(roi,t[::-1,::-1],mode='valid')
            score=(2*hits)/(dots+count+1e-6)
            yy,xx=np.unravel_index(score.argmax(),score.shape)
            best.append((float(score[yy,xx]),int(ox+xx+w//2),int(oy+yy+h//2)))
            score[max(0,yy-h):yy+h+1,max(0,xx-w):xx+w+1]=0
            yy,xx=np.unravel_index(score.argmax(),score.shape)
            best.append((float(score[yy,xx]),int(ox+xx+w//2),int(oy+yy+h//2)))
    if not best:return None
    v,x,y=max(best)
    if v<.49 or any(v-z<.055 and (abs(i-x)>45 or abs(j-y)>40) for z,i,j in best):return None
    return x,y,round(v,3)
def card(im):
    a=np.asarray(view(im)).astype('int16');r,g,b=a[268:485,90:460].transpose(2,0,1)
    darkcyan=(g>=r+3)&(abs(b-g)<25)&(g>24)&(g<125)
    rows=np.flatnonzero(darkcyan.mean(axis=1)>.50);groups=np.split(rows,np.flatnonzero(np.diff(rows)!=1)+1)
    for group in groups:
        if len(group)>=38 and 310<=int(group.mean())+268<=414:return 230,268+int(group.mean())
    return None
def frame_diff(a,b):return a.size==b.size and ImageChops.difference(a.convert('RGB'),b.convert('RGB')).getbbox() is not None

def map_rendered(im):
    a=np.asarray(view(im)).astype('int16');head=a[52:210,110:1170];body=a[270:640,120:1160]
    grey=((head.min(2)>95)&((head.max(2)-head.min(2))<70)).mean()
    return bool(grey>.35 and (body.max(2)<42).mean()>.63 and (body.min(2)>165).mean()>.0018)
