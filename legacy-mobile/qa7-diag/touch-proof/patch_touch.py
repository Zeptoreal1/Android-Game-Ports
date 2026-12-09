"""QA-only proof that an Android lane touch raised the real song hit counter."""
from pathlib import Path

def replace_once(s, old, new):
    if s.count(old) != 1:
        raise ValueError('touch-judgment source anchor drifted')
    return s.replace(old, new, 1)

def patch_haxe(s):
    before = "\tfunction laneInputEvent(lane:Int,press:Bool):Void {"
    s=replace_once(s,before,"\t#if LEGACY_UNLOCKED_QA\n\tvar legacyQAFromLane:Bool = false;\n\tvar legacyQAClockBucket:Int = -1;\n\t#end\n"+before)
    before = "\t\tif(press)onInputPress(event);else onInputRelease(event);"
    after = """\t\t#if LEGACY_UNLOCKED_QA
\t\tlegacyQAFromLane = press;
\t\t#end
\t\tif(press)onInputPress(event);else onInputRelease(event);
\t\t#if LEGACY_UNLOCKED_QA
\t\tlegacyQAFromLane = false;
\t\t#end"""
    s=replace_once(s,before,after)
    before = "\t\t\t\t\tfield.onNoteHit.dispatch(topNote, field);"
    s=replace_once(s,before,"""\t\t\t\t\t#if (android && LEGACY_UNLOCKED_QA)
\t\t\t\t\tfinal qaHitsBefore:Int = songHits;
\t\t\t\t\tfinal qaTouch = legacyQAFromLane && !cpuControlled && field.playerControls && !field.autoPlayed;
\t\t\t\t\t#end
"""+before+"""
\t\t\t\t\t#if (android && LEGACY_UNLOCKED_QA)
\t\t\t\t\tif (qaTouch && songHits > qaHitsBefore)
\t\t\t\t\t\ttrace('LegacyQA:touch-hit:' + (isStoryMode ? 'story' : 'freeplay') + ':' + Paths.sanitize(SONG.song)
\t\t\t\t\t\t\t+ ':' + key + ':' + Math.round(topNote.strumTime) + ':' + songHits);
\t\t\t\t\t#end""")
    before = "\toverride public function update(elapsed:Float):Void\n\t{"
    s=replace_once(s,before,before+"""
\t\t#if (android && LEGACY_UNLOCKED_QA)
\t\tif (!startingSong && !paused && !endingSong && audio != null && audio.inst != null && audio.inst.playing && Paths.sanitize(SONG.song) == 'sussus-moogus')
\t\t{
\t\t\tfinal qaMs = Math.floor(getSongTime());
\t\t\tfinal qaBucket = Std.int(qaMs / 100);
\t\t\tif (qaMs >= 17000 && qaMs <= 26000 && qaBucket > legacyQAClockBucket)
\t\t\t{
\t\t\t\tlegacyQAClockBucket = qaBucket;
\t\t\t\ttrace('LegacyQA:touch-clock:' + qaMs);
\t\t\t}
\t\t}
\t\t#end""")
    return s

if __name__=='__main__':
    import sys
    p=Path(sys.argv[1])/'source/funkin/states/PlayState.hx'
    p.write_text(patch_haxe(p.read_text()))
