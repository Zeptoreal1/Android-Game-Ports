import base64,hashlib,io,json,os
from pathlib import Path
try:from PIL import Image
except ImportError:Image=None
p=Path('qa7-evidence')
if p.is_dir():
    print('Candidate APK:',(p/'apk.sha256').read_text().strip() if (p/'apk.sha256').exists() else 'not verified')
    print((p/'summary.json').read_text() if (p/'summary.json').exists() else 'Emulator test incomplete; no route results.')
    for d in sorted(f for f in p.iterdir() if f.is_dir()):
        print('ATTEMPT',d.name)
        for key in ('events.jsonl','crash.txt'):
            if (d/key).is_file():print('\n'.join((d/key).read_text(errors='replace').splitlines()[-24:]))
        if not Image:continue
        for name in ('03-main-state','03-main-rendered','05-story-selected','05-freeplay-rendered','06-song-start','07-song-progress','08-touch-hit','failure-same-pid','failure-unattributed-display'):
            f=d/(name+'.png')
            if not f.is_file():continue
            im=Image.open(f).convert('RGB');im.thumbnail((640,360));out=io.BytesIO();im.save(out,format='JPEG',quality=57)
            b=out.getvalue()
            if len(b)>120000:continue
            outname=d.name+'-'+name+'.jpg'
            enc=base64.b64encode(b).decode()
            print('LEGACY_SHOT_BEGIN',outname,len(b),hashlib.sha256(b).hexdigest())
            for i in range(0,len(enc),180):print('LEGACY_SHOT_DATA',enc[i:i+180])
            print('LEGACY_SHOT_END',outname)
else:print('No verified APK or emulator evidence.')
