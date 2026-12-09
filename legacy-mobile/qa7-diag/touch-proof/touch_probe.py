"""Probe one original chart on a disposable Android emulator. Never credits autoplay."""
import re,time
RIGHT = (19200,20400,21000,22400,22800,23600,24400,25200)
HIT = re.compile(r'^LegacyQA:touch-hit:(story|freeplay):sussus-moogus:3:(\d+):([1-9]\d*)$')
CLOCK = re.compile(r'^LegacyQA:touch-clock:(\d+)$')

def proof(events, mode, attempted):
    for e in events:
        m=HIT.fullmatch(e)
        if m and m[1]==mode and int(m[2]) in attempted:
            return (int(m[2]),int(m[3]))
    return None

def verify(case, visible, Fail):
    before=case.ev()
    if any(e.startswith('LegacyQA:touch-hit:') for e in before):
        raise Fail('touch judgment observed before the automated lane input')
    attempted=set()
    start=time.monotonic()
    while time.monotonic()-start<32 and len(attempted)<len(RIGHT):
        t=time.monotonic()
        ev=case.ev()
        if hit:=proof(ev,case.mode,attempted):
            frame=case.shot('08-touch-hit')
            if not visible(frame):raise Fail('touch proved but resulting gameplay frame not visible')
            case.note('touch-judgment-verified',chart_time_ms=hit[0],song_hits=hit[1],attempted=sorted(attempted))
            return True
        values=[int(m[1]) for e in ev if (m:=CLOCK.fullmatch(e))]
        if not values:
            time.sleep(.20)
            continue
        observed=values[-1]+round((time.monotonic()-t)*500)
        if observed>RIGHT[-1]+400:break
        goal=next((n for n in RIGHT if n not in attempted and 160<=n-observed<=800),None)
        if goal is None:
            time.sleep(.12)
            continue
        time.sleep(max(0,(goal-observed-120)/1000))
        attempted.add(goal)
        case.note('timed-right-lane-attempt',chart_time_ms=goal,estimated_clock_ms=observed)
        case.tp((1120,550))
    raise Fail('no same-PID touch judgment for a timed player note')
