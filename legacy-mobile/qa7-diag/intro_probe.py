"""Actual disposable-emulator runs only. Additional intro evidence; no fabricated passes."""
import json, os, re, subprocess, sys, time
from pathlib import Path
from driver import A, Case, Fail, PKG, ROOT, SERIAL, events, ordered, txt
from vision import labels
RX=re.compile(r'^I/trace\s*\(\s*(\d+)\s*\):\s+(?:source/)?Splash\.hx:\d+:\s+LegacyIntroVideo:([A-Za-z0-9:-]+)\s*$')
def video_events(log,pid):
    return [m[2] for l in log.splitlines() if (m:=RX.fullmatch(l)) and m[1]==pid]
def path_ok(v,mode):
    if mode not in ('natural','skip'):return False
    reason='ended-or-start-failed' if mode=='natural' else 'skip-or-finish'
    a=['load:true','play:true']
    if mode=='natural':a+=['end','dispose-begin:'+reason,'dispose-end:'+reason,'finish']
    else:a+=['finish','dispose-begin:'+reason,'dispose-end:'+reason]
    return ordered(v,a) and any(x in v[:v.index('dispose-begin:'+reason)] for x in ('format','opening')) and not ('load:false' in v or 'play:false' in v) and sum(x.startswith('dispose-end:') for x in v)==1 and (mode!='skip' or 'end' not in v)
def front(raw,pkg):
    top=[l for l in raw.splitlines() if 'topResumedActivity' in l and 'ActivityRecord{' in l] or [l for l in raw.splitlines() if 'mResumedActivity' in l and 'ActivityRecord{' in l]
    comps={m.group(1) for l in top if (m:=re.search(r'\bu\d+\s+([A-Za-z0-9_.]+/[A-Za-z0-9_.$]+)',l))}
    return len(comps)==1 and next(iter(comps)).split('/')[0]==pkg
def guard(c):
    c.alive()
    if not front(txt(A('shell','dumpsys','activity','activities',t=5)),PKG):raise Fail('no unambiguous top/resumed candidate activity')
    c.alive()
def run(c,mode):
    c.start(); warned=False; skipped=False; intro=None
    deadline=time.monotonic()+100; last_ocr=0
    while time.monotonic()<deadline:
        guard(c); state=c.ev();v=video_events(c.log,c.pid)
        if v!=intro:c.note('intro-markers',seen=v);intro=v
        if mode=='skip' and not skipped and 'play:true' in v and any(x in v for x in ('format','opening')) and 'end' not in v:
            c.shot('02-intro-before-one-skip');c.tp((640,360));c.note('intentional-intro-skip');skipped=True
        if 'LegacyQA:title-ready' in state and path_ok(v,mode):
            break
        if not warned and time.monotonic()-last_ocr>1.2 and not v:
            im=c.shot();seen=labels(im,'warning'); last_ocr=time.monotonic()
            if seen and c.branch in seen:
                c.tp(seen[c.branch]);warned=True;c.note('observed-warning-choice',choice=c.branch)
        time.sleep(.35)
    else:raise Fail('missing current-PID ownership path and title-ready')
    if mode=='skip' and not skipped:raise Fail('no intentional skip input')
    c.shot('02-title-before-idle'); until=time.monotonic()+12
    while time.monotonic()<until:
        guard(c); c.ev(); time.sleep(.45)
    c.shot('02-title-after-idle');guard(c);state=c.ev()
    if 'LegacyQA:main-ready' in state:raise Fail('not an idle-at-title run')
    if not path_ok(video_events(c.log,c.pid),mode):raise Fail('late/duplicate/unexpected disposal')
    c.note('same-pid-title-idle-12s',input_during_idle=False)
def main():
    if not re.fullmatch('emulator-[0-9]+',SERIAL) or txt(A('shell','getprop','ro.kernel.qemu'))!='1':raise SystemExit('disposable emulator required')
    reports=[]
    for n,mode in enumerate(('natural','skip'),1):
        c=Case('intro',('disable','enable')[n-1],mode,n,None); passed=False;failure=''
        try:run(c,mode);passed=True
        except (Fail,ValueError,OSError,subprocess.SubprocessError) as e:failure=str(e)[:300]
        finally:c.finish()
        report=dict(candidate_sha256=os.environ['LEGACY_DIAG_SHA256'],test=mode,pid=c.pid,passed=passed,error=failure,markers=video_events(c.log,c.pid))
        reports.append(report); print('DIAG_INTRO_RESULT '+json.dumps(report),flush=True)
        (ROOT/'intro-summary.json').write_text(json.dumps(reports,indent=2))
    return 0 if all(r['passed'] for r in reports) else 1
if __name__=='__main__':sys.exit(main())
