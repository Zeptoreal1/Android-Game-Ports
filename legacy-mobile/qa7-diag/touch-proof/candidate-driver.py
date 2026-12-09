#!/usr/bin/env python3
"""Exact-binary Android emulator retest; diagnostics never become touch passes."""
import io,json,os,re,signal,subprocess,sys,time
from pathlib import Path
from PIL import Image
from touch_probe import verify as verify_note_hit
from vision import visible,labels,ship_atlas,ship_point,card,frame_diff,map_rendered

PKG='io.vsimpostor.legacy.qa.unlocked'
SONG='sussus-moogus'
SERIAL=os.environ.get('ANDROID_SERIAL','')
ROOT=Path(os.environ.get('QA7_EVIDENCE','qa7-evidence'))
REC=bool(int(os.environ.get('QA7_RECORD','1')))
MARK=re.compile(r'^I/trace\s*\(\s*(\d+)\s*\):\s+source/funkin/(?:[\w/]+\.hx):\d+:\s+(Legacy(?:QA|Boot):[\w:.,-]+)\s*$')
def events(raw,pid):return [m[2] for line in raw.splitlines() if (m:=MARK.fullmatch(line)) and m[1]==pid]
def ordered(ev,seq):
    i=0
    for item in ev:
        if i<len(seq) and item==seq[i]:i+=1
    return i==len(seq)
def last_node(ev):
    return next((s.split(':')[-1] for s in reversed(ev) if s.startswith('LegacyQA:story-node:')),None)
def pixel(p,size):
    x,y=p;w,h=size
    if not (0<=x<1280 and 0<=y<720 and w>h>0):raise ValueError('invalid logical point/drawable')
    return (int(x)*w//1280,int(y)*h//720)
def cmd(args,seconds=10,check=True):
    return subprocess.run([str(v) for v in args],capture_output=True,timeout=max(.1,seconds),check=check)
def A(*args,t=10,check=True):return cmd(['adb','-s',SERIAL,*args],t,check)
def txt(proc):return proc.stdout.decode(errors='replace').strip()
def stage_chain(mode):
    return (['LegacyBoot:story:before-chart','LegacyQA:story-chart:'+SONG] if mode=='story' else ['LegacyBoot:freeplay:before-chart','LegacyQA:freeplay-chart:'+SONG])+['LegacyBoot:play:stage-built','LegacyBoot:play:audio-populated','LegacyQA:song-start:'+mode+':'+SONG,'LegacyQA:song-progress:'+mode+':'+SONG]
def prechart(ev,mode):
    if mode!='story':return True
    marker='LegacyBoot:story:before-chart'
    # The selected node at the actual chart entry must still be week1.
    return any(e==marker and last_node(ev[:i])=='week1' for i,e in enumerate(ev))
def session_chain(ev,mode,include_clock=True):
    target=stage_chain(mode) if include_clock else stage_chain(mode)[:-1]
    active=0;idx=0;node=None
    ready='LegacyBoot:story:camera-ready' if mode=='story' else 'LegacyBoot:freeplay:initial-section-ready'
    for s in ev:
        if s=='LegacyBoot:main:mode-dispatch':
            active=1;idx=0;node=None
        elif s==ready and active==1:active=2
        elif s in ('LegacyBoot:freeplay:initial-section-ready','LegacyBoot:story:camera-ready') and s!=ready:
            active=0;idx=0;node=None
        elif active==2:
            if mode=='story' and s.startswith('LegacyQA:story-node:'):
                node=s.rsplit(':',1)[-1];idx=0
            elif s==target[0]:idx=int(mode!='story' or node=='week1')
            elif s.startswith(('LegacyQA:freeplay-chart:','LegacyQA:story-chart:')) and (idx!=1 or s!=target[1]):idx=0
            elif idx and idx<len(target) and s==target[idx]:idx+=1
    return idx==len(target)
class Fail(Exception):pass
class Case:
    def __init__(self,mode,branch,kind,n,templates):
        self.mode,self.branch,self.kind,self.n=mode,branch,kind,n
        self.dir=ROOT/f'{mode}-{n}-{branch}-{kind}';self.dir.mkdir()
        self.pid=None;self.templates=templates;self.deadline=time.monotonic()+165;self.log=''
        self.steps=[];self.size=None;self.clip=False;self.root_seen=False;self.lastframe=None;self.song_played=False;self.touch_judgment=False
    def note(self,name,**facts):
        obj={'time_utc':time.strftime('%Y-%m-%dT%H:%M:%SZ',time.gmtime()),'monotonic':round(time.monotonic(),3),'pid':self.pid,'stage':name,**facts}
        self.steps.append(obj)
        with (self.dir/'events.jsonl').open('a') as f:f.write(json.dumps(obj)+'\n')
    def alive(self):
        if time.monotonic()>self.deadline:raise Fail('case deadline')
        got=txt(A('shell','pidof',PKG,check=False,t=4))
        if got!=self.pid:raise Fail('same-PID check failed (wanted '+str(self.pid)+', got '+str(got)+')')
    def foreground(self):
        self.alive()
        a=txt(A('shell','dumpsys','activity','activities',t=5))
        if not any(PKG+'/' in l and ('mResumedActivity' in l or 'topResumedActivity' in l) for l in a.splitlines()):raise Fail('app not foreground')
    def ev(self,dead=False):
        if not dead:self.alive()
        raw=txt(A('logcat','-d','-v','brief','--pid='+self.pid,t=8))
        if raw:self.log=raw
        return events(self.log,self.pid)
    def wait(self,pred,seconds,required=True,stage='state signal'):
        self.note('waiting',expected=stage,seconds=seconds)
        until=min(self.deadline,time.monotonic()+seconds)
        while time.monotonic()<until:
            if pred(self.ev()):return True
            time.sleep(.6)
        if required:raise Fail('timed out: '+stage)
        return False
    def shot(self,label=None):
        self.foreground()
        raw=A('exec-out','screencap','-p',t=6).stdout
        im=Image.open(io.BytesIO(raw)).convert('RGB')
        self.foreground()
        if not im.width>im.height>0:raise Fail('not landscape')
        self.size=im.size;self.lastframe=raw
        if label:(self.dir/(label+'.png')).write_bytes(raw);self.note(label,drawable=im.size)
        return im
    def find(self,which,func,seconds=15):
        until=min(self.deadline,time.monotonic()+seconds)
        while time.monotonic()<until:
            im=self.shot()
            pos=func(im)
            if pos:
                (self.dir/(which+'.png')).write_bytes(self.lastframe);self.note(which,observed=pos);return pos
            time.sleep(.7)
        if self.lastframe:(self.dir/('unrecognized-'+which+'.png')).write_bytes(self.lastframe)
        raise Fail('rendered '+which+' target not recognized')
    def tp(self,p):
        self.foreground();x,y=pixel(p,self.size)
        self.note('input-touch',logical=p,physical=[x,y]);A('shell','input','touchscreen','swipe',x,y,x,y,110)
    def key(self,code):
        self.foreground();self.note('input-keyboard-diagnostic',key=code);A('shell','input','keyevent',code)
    def swipe(self,p,q):
        self.foreground();start=pixel(p,self.size);end=pixel(q,self.size);self.note('input-swipe',physical=[start,end])
        A('shell','input','touchscreen','swipe',*start,*end,340)
    def start(self):
        # No physical devices and no package other than the QA7 sibling may be cleared.
        if not re.fullmatch('emulator-[0-9]+',SERIAL) or PKG!='io.vsimpostor.legacy.qa.unlocked':raise Fail('disposable emulator guard')
        A('shell','am','force-stop',PKG)
        if txt(A('shell','pm','clear',PKG))!='Success':raise Fail('pm clear failed')
        A('logcat','-b','all','-c')
        comps=txt(A('shell','cmd','package','resolve-activity','--brief','-a','android.intent.action.MAIN','-c','android.intent.category.LAUNCHER',PKG)).splitlines()
        if not comps or not re.fullmatch(re.escape(PKG)+r'/[A-Za-z0-9_.$]+',comps[-1]):raise Fail('unexpected signed app component')
        res=A('shell','am','start','-W','-n',comps[-1],t=14)
        (self.dir/'start.txt').write_bytes(res.stdout)
        for _ in range(15):
            got=txt(A('shell','pidof',PKG,check=False,t=3))
            if re.fullmatch('[0-9]+',got):self.pid=got;break
            time.sleep(.5)
        if self.pid is None:raise Fail('no process after cold start')
        self.foreground();self.note('cold-launch',component=comps[-1])
    def video(self):
        if not REC:return
        # Fixed 13s, silent. Android's screenrecord finalizes its own MP4.
        remote='/data/local/tmp/qa7-'+self.mode+'-'+str(self.n)+'.mp4'
        file=self.dir/'gameplay-candidate-silent.mp4'
        try:
            self.foreground()
            r=A('shell','screenrecord','--time-limit','13','--bit-rate','3500000',remote,t=22,check=False)
            self.foreground()
            if r.returncode or A('pull',remote,str(file),t=15,check=False).returncode:self.note('video-unavailable');return
            d=json.loads(txt(cmd(['ffprobe','-v','error','-show_entries','stream=codec_type,width,height:format=duration','-of','json',file],10)))
            streams=d.get('streams',[]);duration=float(d['format']['duration'])
            if duration<9 or not any(v.get('codec_type')=='video' and v.get('width',0)>v.get('height',0)>0 for v in streams):self.note('video-short-or-invalid');return
            cmd(['ffmpeg','-nostdin','-v','error','-xerror','-i',file,'-f','null','-'],24)
            # Archive sampled actual frames. Differences are only a visual-review candidate.
            samples=[]
            for idx,t in enumerate((1,5,9)):
                tgt=self.dir/f'clip-frame-{idx}.png'
                cmd(['ffmpeg','-nostdin','-v','error','-ss',str(t),'-i',file,'-frames:v','1',tgt],8)
                with Image.open(tgt) as im:samples.append(im.convert('RGB'))
            if not all(visible(im) for im in samples) or not any(frame_diff(samples[i],samples[i+1]) for i in (0,1)):
                self.note('video-static-or-unverified');return
            self.clip=True;self.note('video-decodes-needs-visual-review',seconds=duration,silent=True)
        except (OSError,ValueError,KeyError,subprocess.SubprocessError) as e:self.note('video-unavailable',error=str(e)[:200])
    def run(self):
        self.start()
        warning=self.find('01-warning',lambda im:labels(im,'warning'),23)
        self.tp(warning[self.branch]);self.note('warning-choice-requested',choice=self.branch)
        title=lambda ev:'LegacyQA:title-ready' in ev
        if not self.wait(title,11,False,'initial title-ready'):
            self.shot('02-intro-before-one-skip');self.tp((640,360))
        self.wait(title,35,stage='title-ready after optional intro skip');self.shot('02-title-state');time.sleep(2)
        main=lambda ev:'LegacyQA:main-ready' in ev
        if not self.wait(main,3,False,'main-ready before first title input'):
            self.tp((1090,660))
            if not self.wait(main,6,False,'main-ready after first title input'):self.tp((1090,660))
        self.wait(main,25,stage='main-ready');self.shot('03-main-state')
        if self.kind=='touch':
            roots=self.find('03-main-rendered',lambda im:labels(im,'main'),18)
            self.root_seen=True;self.tp(roots['storymode' if self.mode=='story' else 'freeplay'])
        else:
            try:self.find('03-main-rendered',lambda im:labels(im,'main'),5);self.root_seen=True
            except Fail as e:
                if not str(e).startswith('rendered '):raise
                self.note('no-rendered-menu-proof-keyboard-diagnostic-only')
            # Fresh, isolated app process; original up clamps to first menu item.
            for _ in range(4):self.key(19);time.sleep(.15)
            if self.mode=='freeplay':self.key(20);time.sleep(.2)
            self.key(66)
        watch=['LegacyBoot:main:mode-dispatch', 'LegacyBoot:story:camera-ready' if self.mode=='story' else 'LegacyBoot:freeplay:initial-section-ready']
        self.wait(lambda ev:ordered(ev,watch),28,stage='ordered main dispatch and '+watch[-1]);self.shot('04-mode')
        if self.mode=='story':
            if self.kind=='touch':
                self.find('04-story-rendered',map_rendered,17)
                self.swipe((450,475),(575,475))
            else:self.key(22)
            self.wait(lambda ev:last_node(ev)=='week1',10,stage='current Story node week1')
            pt=self.find('05-story-selected',lambda im:ship_point(im,self.templates),12)
            if last_node(self.ev())!='week1':raise Fail('latest selected node changed before activation')
            if self.kind=='touch':self.tp(pt[:2])
            else:self.key(66)
        elif self.kind=='touch':
            pt=self.find('05-freeplay-rendered',card,18);self.tp(pt)
        else:self.key(66)
        chain=stage_chain(self.mode)
        self.wait(lambda ev:session_chain(ev,self.mode,False),60,stage='ordered '+self.mode+' chart/stage/audio/song-start')
        f1=self.shot('06-song-start')
        self.wait(lambda ev:session_chain(ev,self.mode,True),16,stage='unpaused '+self.mode+' instrumental clock >1 second')
        time.sleep(1.2);f2=self.shot('07-song-progress')
        if not all(visible(i) for i in (f1,f2)) or not frame_diff(f1,f2):raise Fail('same or visually insufficient gameplay frames')
        self.song_played=True
        self.note('named-song-clock-and-changing-frames',song=SONG,manual_visual_required=True)
        if self.kind=='touch':self.touch_judgment=verify_note_hit(self,visible,Fail)
        self.video()
    def finish(self):
        if self.pid:
            try:self.ev(dead=True)
            except Exception:pass
        (self.dir/'app-log.txt').write_text(self.log)
        for name,args in [('crash',('logcat','-b','crash','-d')),('exit-info',('shell','dumpsys','activity','exit-info',PKG))]:
            try:(self.dir/(name+'.txt')).write_bytes(A(*args,check=False,t=5).stdout)
            except subprocess.SubprocessError:pass
def main():
    ROOT.mkdir(exist_ok=True)
    if not re.fullmatch('emulator-[0-9]+',SERIAL):raise SystemExit('disposable emulator serial required')
    if txt(A('shell','getprop','ro.kernel.qemu'))!='1':raise SystemExit('device is not a QEMU emulator')
    templates=ship_atlas(os.environ['APK'])
    reports=[]
    for mode in ('story','freeplay'):
        order=('disable','enable') if mode=='story' else ('enable','disable')
        for n,(branch,kind) in enumerate(((order[0],'touch'),(order[1],'touch'),(order[1],'keyboard')),1):
            if kind=='keyboard' and any(r['mode']==mode and r['input']=='touch' and r['touch_judgment_verified'] for r in reports):continue
            c=Case(mode,branch,kind,n,templates);ok=False;error=''
            try:c.run();ok=True
            except (Fail,ValueError,OSError,subprocess.SubprocessError) as e:
                error=str(e)[:300]
                try:
                    if c.pid:c.shot('failure-same-pid')
                except Exception:
                    try:(c.dir/'failure-unattributed-display.png').write_bytes(A('exec-out','screencap','-p',check=False,t=5).stdout)
                    except Exception:pass
            finally:c.finish()
            report=dict(mode=mode,branch=branch,input=kind,pid=c.pid,rendered_main=c.root_seen,
                named_song_clock_frames=c.song_played,touch_judgment_verified=c.touch_judgment,case_completed=ok,decoded_silent_video=c.clip,error=error)
            reports.append(report);print(json.dumps(report),flush=True)
            (ROOT/'summary.json').write_text(json.dumps(reports,indent=2))
    # A keyboard-only success is diagnostic; it cannot pass a touchscreen acceptance test.
    return 0 if all(any(r['mode']==m and r['branch']==b and r['input']=='touch' and r['named_song_clock_frames'] and r['touch_judgment_verified'] and r['case_completed'] for r in reports) for m in ('story','freeplay') for b in ('enable','disable')) else 1
if __name__=='__main__':sys.exit(main())
