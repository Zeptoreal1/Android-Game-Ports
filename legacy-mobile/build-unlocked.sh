#!/usr/bin/env bash
set -euo pipefail
root="$PWD"; build="$RUNNER_TEMP/legacy-build"; source="$build/engine"
ref=c5455d2acb055fe902b4d7599d73056fe21d4eb9
mkdir -p "$build"/{haxe,neko,tools,tests/funkin/input/mobile} "$root/legacy-evidence"
curl -fsSL --retry 3 https://github.com/HaxeFoundation/haxe/releases/download/4.3.7/haxe-4.3.7-linux64.tar.gz | tar -xz --strip-components=1 -C "$build/haxe"
curl -fsSL --retry 3 https://github.com/HaxeFoundation/neko/releases/download/v2-4-0/neko-2.4.0-linux64.tar.gz | tar -xz --strip-components=1 -C "$build/neko"
export PATH="$build/haxe:$build/neko:$PATH" NEKOPATH="$build/neko" LD_LIBRARY_PATH="$build/neko"
git init -q "$source"
git -C "$source" remote add origin https://github.com/MotorFrogLLC/impostorLegacyPublic.git
git -C "$source" sparse-checkout init --cone
git -C "$source" sparse-checkout set source projFiles assets content
git -C "$source" fetch --depth 1 --filter=blob:none origin "$ref"
git -C "$source" checkout --detach "$ref"
git -C "$source" apply "$root/legacy-android/touch.patch"
# Use a separate app identity for unlocked QA so it cannot overwrite the normal APK or its saves.
python3 - "$source/Project.xml" <<'LEGACY_UNLOCKED_ID_PY'
from pathlib import Path
import sys
p = Path(sys.argv[1])
old = '<app if="android" package="io.vsimpostor.legacy.android" packageName="io.vsimpostor.legacy.android" />'
new = '<app if="android" title="VS Impostor Legacy Unlocked QA" package="io.vsimpostor.legacy.qa.unlocked" packageName="io.vsimpostor.legacy.qa.unlocked" />'
s = p.read_text()
if s.count(old) != 1:
    raise SystemExit('Legacy Android Project.xml identity anchor changed')
p.write_text(s.replace(old, new, 1))
LEGACY_UNLOCKED_ID_PY
# Label Android route entry and song startup, so a native shutdown has a last-known phase.
python3 - "$source" <<'PY'
from pathlib import Path
import sys

states = Path(sys.argv[1]) / 'source/funkin/states'
marks = [["MainMenuState","switch (curMenuItem)","main:mode-dispatch","before"],["StoryMenuState","maze = new StoryNode('root');","story:before-root-node","before"],["StoryMenuState","initStory();","story:before-init","before"],["StoryMenuState","PlayState.SONG = Chart.fromSong(PlayState.storyMeta.playlist[0], PlayState.storyMeta.difficulty);","story:before-chart","before"],["FreeplayState","CosmeticsSubstate.preloadForFreeplay();","freeplay:before-cosmetics","before"],["FreeplayState","addWeeks();","freeplay:before-add-weeks","before"],["FreeplayState","final ret = PlayState.prepareForSong(song);","freeplay:before-chart","before"],["PlayState","FlxG.sound.music?.stop();","play:create","before"],["PlayState","stage = new Stage(SONG.stage);","play:before-stage","before"],["PlayState","stage.buildStage();","play:before-stage-build","before"],["PlayState","songStartCallback();","play:before-countdown","before"],["PlayState","FunkinAssets.cache.clearUnusedMemory();","play:before-cache-trim","before"],["StoryMenuState","FlxG.camera.snapToTarget();","story:camera-ready","after"],["FreeplayState","changeSection(0, false);","freeplay:initial-section-ready","after"],["PlayState","stage.buildStage();","play:stage-built","after"],["PlayState","audio.populate(SONG);","play:before-audio-populate","before"],["PlayState","audio.populate(SONG);","play:audio-populated","after"],["PlayState","FunkinAssets.cache.clearUnusedMemory();","play:cache-trimmed","after"]]
for state, anchor, stage, side in marks:
    path = states / (state + '.hx')
    lines = path.read_text().splitlines(keepends=True)
    matches = [i for i, line in enumerate(lines) if line.strip() == anchor]
    if len(matches) != 1:
        raise SystemExit(f'Expected one Legacy phase anchor: {state}:{stage}')
    i = matches[0]
    indent = lines[i][:len(lines[i]) - len(lines[i].lstrip())]
    lines.insert(i + (1 if side == "after" else 0), indent + "#if android\n" + indent + "trace('LegacyBoot:" + stage + "');\n" + indent + "#end\n")
    path.write_text(''.join(lines))

# Do not dispatch Story/gameplay from a missing node during a touch transition.
story = states / 'StoryMenuState.hx'
code = story.read_text()
anchor = "\t\tvar node:StoryNode = cast cruiser.followingNode;\n\t\t\n\t\tif (node.curScript?.executeFunc('onAccept', [], node) == ScriptConstants.STOP_FUNC) return;"
if code.count(anchor) != 1:
    raise SystemExit('Legacy Story accept anchor changed')
replacement = anchor.replace("\n\t\t\n", "\n\t\t#if android\n\t\tif (node == null) return;\n\t\t#end\n\t\t\n", 1)
story.write_text(code.replace(anchor, replacement, 1))

# Ignore stale or unavailable song entries instead of dereferencing them on touch.
freeplay = states / 'FreeplayState.hx'
code = freeplay.read_text()
anchor = "\tfunction acceptSong()\n\t{\n\t\tvar s:SongInformation = week_songs[curSelect];"
if code.count(anchor) != 1:
    raise SystemExit('Legacy Freeplay accept anchor changed')
guard = "\n\t\t#if android\n\t\tif (week_songs == null || curSelect < 0 || curSelect >= week_songs.length) return;\n\t\t#end"
replacement = anchor.replace("\n\t\tvar s:", guard + "\n\t\tvar s:", 1)
replacement += "\n\t\t#if android\n\t\tif (s == null) return;\n\t\t#end"
freeplay.write_text(code.replace(anchor, replacement, 1))

# Keep APK-manifest lookups on a single-slash path, including Cosmicube item grids.
cube = states.parent / 'data/CosmicubeData.hx'
code = cube.read_text()
anchor = "getShopItems('$dir/$fileName/', meta)"
if code.count(anchor) != 1:
    raise SystemExit('Legacy Cosmicube item directory anchor changed')
cube.write_text(code.replace(anchor, "getShopItems('$dir$fileName/', meta)", 1))
PY
cat > "$build/nav.py" <<'LEGACY_NAV_PY'
from pathlib import Path
import re, sys
import xml.etree.ElementTree as ET

def once(s, old, new):
    if s.count(old) != 1:
        raise SystemExit(f'Legacy nav anchor mismatch ({s.count(old)}): {old!r}')
    return s.replace(old, new, 1)

def apply_source(root):
    base = root / 'source/funkin'
    edits = {}
    p = base / 'input/Controls.hx'
    s = p.read_text()
    s = once(s, 'instance = new Controls(\'player\', Solo);', '''instance = new Controls('player', Solo);
        #if android
        FlxG.signals.preUpdate.add(pollLegacyAndroidBack);
        #end''')
    s = once(s, 'inline function get_BACK() return _back.check();', '''inline function get_BACK() return _back.check() #if android || legacyAndroidBack #end;
    #if android
    public static var legacyAndroidBack(default, null):Bool = false;
    static var legacyReadBack:Dynamic;
    static function pollLegacyAndroidBack():Void {
        if (legacyReadBack == null)
            legacyReadBack = lime.system.JNI.createStaticMethod("io/vsimpostor/legacy/qa/unlocked/MainActivity", "consumeLegacyBack", "()Z");
        legacyAndroidBack = legacyReadBack();
    }
    #end''')
    edits[p] = s

    p = base / 'states/options/OptionsState.hx'
    s = once(p.read_text(), 'if (controls.BACK)\n', 'if (controls.BACK #if android && subState == null #end)\n')
    # The input belongs to the active overlay, not to persistentUpdate's parent.
    s = once(s, 'mobileTouch.poll(elapsed);', 'mobileTouch.poll(elapsed);\n        if (subState != null) { super.update(elapsed); return; }')
    edits[p] = s

    p = base / 'states/substates/CreditsRollSubState.hx'
    s = p.read_text()
    s = once(s, 'public var camCredits:FlxCamera;', '''public var camCredits:FlxCamera;
    #if android
    final legacyBackTouch = new funkin.input.mobile.MenuTouch();
    var legacyBackIcon:flixel.FlxSprite;
    #end''')
    s = once(s, 'initStateScript();', '''initStateScript();
        #if android
        if (canSkip) {
            legacyBackIcon = new flixel.FlxSprite(18, 18).loadGraphic(funkin.Paths.image('menu/common/menuBack'));
            legacyBackIcon.scrollFactor.set();
            legacyBackIcon.cameras = [camCredits];
            add(legacyBackIcon);
        }
        #end''')
    s = once(s, 'if (controls.BACK && canSkip)', '''#if android
        legacyBackTouch.poll(elapsed);
        #end
        if (canSkip && (controls.BACK #if android || legacyBackTouch.hit(legacyBackIcon, camCredits) #end))''')
    edits[p] = once(s, 'close();', 'close();\n            return;')

    p = base / 'states/options/NoteOffsetState.hx'
    s = once(p.read_text(), 'public var camHUD:FlxCamera;', '''public var camHUD:FlxCamera;
    #if android
    final legacyBackTouch = new funkin.input.mobile.MenuTouch();
    var legacyBackIcon:FlxSprite;
    #end''')
    s = once(s, 'add(timeTxt);', '''add(timeTxt);
        #if android
        legacyBackIcon = new FlxSprite(18, 18).loadGraphic(funkin.Paths.image('menu/common/menuBack'));
        legacyBackIcon.scrollFactor.set();
        legacyBackIcon.cameras = [camHUD];
        add(legacyBackIcon);
        #end''')
    s = once(s, 'if (controls.BACK)', '''#if android
        legacyBackTouch.poll(elapsed);
        #end
        if (controls.BACK #if android || legacyBackTouch.hit(legacyBackIcon, camHUD) #end)''')
    edits[p] = once(s, 'FlxG.switchState(funkin.states.options.OptionsState.new);', 'FlxG.switchState(funkin.states.options.OptionsState.new);\n                return;')
    for p, s in edits.items():
        p.write_text(s)

def apply_android(android):
    found = list((android / 'java').rglob('MainActivity.java'))
    if len(found) != 1:
        raise SystemExit(f'Legacy navigation expected exactly one MainActivity: {found}')
    p = found[0]
    java = p.read_text()
    if not re.search(r'^package io\.vsimpostor\.legacy\.qa\.unlocked;', java, re.M):
        raise SystemExit('Unexpected Legacy MainActivity package')
    java = once(java, 'public class MainActivity extends org.haxe.lime.GameActivity {', '''public class MainActivity extends org.haxe.lime.GameActivity {
    private static final java.util.concurrent.atomic.AtomicBoolean legacyBack =
        new java.util.concurrent.atomic.AtomicBoolean();
    public static boolean consumeLegacyBack() { return legacyBack.getAndSet(false); }
    @Override protected void onCreate(android.os.Bundle state) {
        super.onCreate(state);
        getWindow().getDecorView().post(this::legacyImmersive);
    }
    @Override public void onWindowFocusChanged(boolean hasFocus) {
        super.onWindowFocusChanged(hasFocus);
        if (hasFocus) getWindow().getDecorView().post(this::legacyImmersive);
    }
    private void legacyImmersive() {
        final android.view.Window w = getWindow();
        final android.view.View decor = w.getDecorView();
        w.clearFlags(android.view.WindowManager.LayoutParams.FLAG_FORCE_NOT_FULLSCREEN);
        android.view.WindowManager.LayoutParams lp = w.getAttributes();
        lp.layoutInDisplayCutoutMode = android.os.Build.VERSION.SDK_INT >= 30
            ? android.view.WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_ALWAYS
            : android.view.WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES;
        w.setAttributes(lp);
            if (android.os.Build.VERSION.SDK_INT >= 30) {
                w.setDecorFitsSystemWindows(false);
                android.view.WindowInsetsController bars = w.getInsetsController();
                if (bars != null) {
                    bars.setSystemBarsBehavior(android.view.WindowInsetsController.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE);
                    bars.hide(android.view.WindowInsets.Type.systemBars());
                }
            } else {
                decor.setSystemUiVisibility(
                    android.view.View.SYSTEM_UI_FLAG_IMMERSIVE_STICKY |
                    android.view.View.SYSTEM_UI_FLAG_LAYOUT_STABLE |
                    android.view.View.SYSTEM_UI_FLAG_LAYOUT_FULLSCREEN |
                    android.view.View.SYSTEM_UI_FLAG_LAYOUT_HIDE_NAVIGATION |
                    android.view.View.SYSTEM_UI_FLAG_FULLSCREEN |
                    android.view.View.SYSTEM_UI_FLAG_HIDE_NAVIGATION
                );
            }
    }
    @Override public void onBackPressed() { legacyBack.set(true); }
    @Override public boolean dispatchKeyEvent(android.view.KeyEvent event) {
        if (event.getKeyCode() != android.view.KeyEvent.KEYCODE_BACK)
            return super.dispatchKeyEvent(event);
        if (event.getAction() == android.view.KeyEvent.ACTION_UP && !event.isCanceled())
            legacyBack.set(true);
        return true;
    }''')
    manifest = android / 'AndroidManifest.xml'
    tree = ET.parse(manifest)
    app = tree.getroot().find('application')
    if app is None:
        raise SystemExit('Legacy generated manifest missing application')
    ns = 'http://schemas.android.com/apk/res/android'
    ET.register_namespace('android', ns)
    app.set(f'{{{ns}}}enableOnBackInvokedCallback', 'false')
    p.write_text(java)
    tree.write(manifest, encoding='utf-8', xml_declaration=True)

if __name__ == '__main__':
    mode, target = sys.argv[1:]
    {'source': apply_source, 'android': apply_android}[mode](Path(target))
LEGACY_NAV_PY
python3 "$build/nav.py" source "$source"
cat > "$build/settings.py" <<'LEGACY_SETTINGS_PY'
from pathlib import Path
import sys
root=Path(sys.argv[1])/'source'
d=root/'funkin/states/options'
out={}
def edit(p,a,b):
 s=out[p] if p in out else p.read_text()
 if s.count(a)!=1: raise SystemExit('missing/nonunique '+str(p)+': '+a)
 out[p]=s.replace(a,b,1)
p=root/'funkin/data/ClientPrefs.hx'
edit(p,'vsyncMode:VsyncMode = OFF;', 'vsyncMode:VsyncMode = #if android ON #else OFF #end;\n\t#if android\n\t@saveVar public static var arrowHitboxes:Bool = false;\n\t#end')
edit(p,'setVSyncMode(ClientPrefs.vsyncMode);','setVSyncMode(ClientPrefs.vsyncMode.toLimeVsyncMode());')
p=d/'OptionsState.hx'
edit(p,"\t\t'misc',","\t\t'misc',\n\t\t#if android 'mobileoptions', #end")
edit(p,'buttonSpacing:Float = 65;', 'buttonSpacing:Float = #if android 57 #else 65 #end;')
edit(p,"\t\t\tcase 'credits':","\t\t\t#if android\n\t\t\tcase 'mobileoptions': openSubState(new MobileOptionsSubState());\n\t\t\t#end\n\t\t\tcase 'credits':")
for i in ('i','txt.ID'):
 a="Lang.str('opt_category_' + options["+i+"])"
 edit(p,a,"options["+i+"] == 'mobileoptions' ? Lang.str('opt_category_mobileoptions', 'Mobile Options') : "+a)
edit(p,'if(!blockAllInput && mobileTouch.gesture.tap) for(txt','if(!blockAllInput && !blockInput && subState == null && mobileTouch.gesture.tap) for(txt')
p=d/'BaseOptionsMenu.hx'
edit(p,"else if(curOption.type=='button')curOption.callback();\n\t\t\tbreak;", """else if(curOption.type=='button')curOption.callback();
            else if (curOption.type!='label') {
                var step = 1;
                for (box in addGroup) if (box.ID == item.ID && mobileTouch.hit(box)) {
                    step = box.animation.curAnim?.name == 'left' ? -1 : 1;
                    break;
                }
                switch (curOption.type) {
                    case 'string':
                        final n = curOption.options.length;
                        if (n > 0) {
                            curOption.curOption = (curOption.curOption + step + n) % n;
                            final i = curOption.curOption;
                            curOption.setValue(curOption.storedValues == null ? curOption.options[i] : curOption.storedValues[i]);
                            reloadCheckboxes();
                        }
                    case 'int' | 'float' | 'percent':
                        final v:Float = FlxMath.bound(curOption.getValue() + step * curOption.changeValue, curOption.minValue, curOption.maxValue);
                        curOption.setValue(curOption.type == 'int' ? Math.round(v) : FlxMath.roundDecimal(v, curOption.decimals));
                    default:
                }
                updateTextFrom(curOption);
                curOption.change();
            }
            refreshOptionVisuals();
            return;""")
p=d/'MobileOptionsSubState.hx'
if p.exists(): raise SystemExit('already exists '+str(p))
out[p]="""package funkin.states.options;
#if android
class MobileOptionsSubState extends BaseOptionsMenu {
    public function new() {
        title = 'mobileoptions';
        rpcTitle = 'Mobile Options';
        final arrows = new Option('Arrow Hitboxes', 'Restrict touch to the bottom arrow hitboxes instead of full-height lanes.', 'arrowHitboxes', 'bool', false);
        arrows.onChange = () -> ClientPrefs.flush();
        addOption(arrows);
        super();
        titleObject.text = Lang.str('opt_category_mobileoptions', 'Mobile Options');
    }
}
#end
"""
for p,s in out.items(): p.write_text(s)
LEGACY_SETTINGS_PY
python3 "$build/settings.py" "$source"
cat > "$build/gameplay.py" <<'LEGACY_GAMEPLAY_PY'
#!/usr/bin/env python3
"""Extend the pinned, touch-patched Legacy checkout with Android note lanes."""
from pathlib import Path
import argparse

MARK = "legacy-android-note-layout-v1"
F = "source/funkin/"
PREFS = F+"data/ClientPrefs.hx"
OPTS = F+"states/options/GameplaySettingsSubState.hx"
PLAY = F+"states/PlayState.hx"
FIELD = F+"objects/note/PlayField.hx"
MOD = F+"game/modchart/ModManager.hx"
REVERSE = F+"game/modchart/modifiers/ReverseModifier.hx"
SCALE = F+"game/modchart/modifiers/ScaleModifier.hx"

def transform(source: Path, check=False):
    candidates = {}
    def edit(path, old, new):
        if path not in candidates:
            candidates[path] = (source/path).read_text()
        text=candidates[path]
        if text.count(old)!=1:
            raise ValueError(f"{path}: expected exactly one upstream marker: {old[:70]!r}")
        candidates[path]=text.replace(old,new,1)

    original=(source/PLAY).read_text()
    if MARK in original:
        if any(MARK not in (source/path).read_text() for path in (PREFS,OPTS,FIELD,MOD,REVERSE,SCALE)):
            raise ValueError("partial prior Android note layout detected")
        return False
    if "arrowHitboxes" not in (source/PREFS).read_text():
        raise ValueError("apply the Mobile Options extension first (ClientPrefs.arrowHitboxes)")
    prefs_old="\t@saveVar public static var downScroll:Bool = false;\n\t\n\t@saveVar public static var middleScroll:Bool = false;"
    edit(PREFS,prefs_old,
         """\t#if android
\t// legacy-android-note-layout-v1: saved desktop layout values do not control Android.
\tpublic static var downScroll(default, set):Bool = true;
\tstatic function set_downScroll(value:Bool):Bool return downScroll = true;
\tpublic static var middleScroll(default, set):Bool = false;
\tstatic function set_middleScroll(value:Bool):Bool return middleScroll = false;
\t#else
"""+prefs_old+"""\n\t#end""")
    edit(OPTS,"\t\t// I'd suggest using \"Downscroll\"","\t\t#if !android // "+MARK+"\n\t\t// I'd suggest using \"Downscroll\"")
    edit(OPTS,"\t\tvar option:Option = new Option(Lang.str('opt_ghosttapping'", "\t\t#end\n\t\tvar option:Option = new Option(Lang.str('opt_ghosttapping'")
    edit(PLAY, "\t\t\tif(t.pressed && t.gameX>=0 && t.gameX<FlxG.width && t.gameY>=0 && t.gameY<FlxG.height)\n\t\t\t\tmask|=1<<Std.int(t.gameX*4/FlxG.width);",
         """\t\t\t// legacy-android-note-layout-v1: keep the existing chord and glide router.
\t\t\tif(t.pressed && t.gameX>=0 && t.gameX<FlxG.width && t.gameY>=0 && t.gameY<FlxG.height
\t\t\t\t&& (!ClientPrefs.arrowHitboxes || t.gameY >= FlxG.height * 0.69))
\t\t\t\tmask|=1<<Std.int(t.gameX*4/FlxG.width);""")
    edit(FIELD,"\t\t\tbabyArrow.downScroll = ClientPrefs.downScroll;",
         """\t\t\t// legacy-android-note-layout-v1: align opponent hold clipping with its upper lane.
\t\t\tbabyArrow.downScroll = #if android ID != 1 #else ClientPrefs.downScroll #end;""")
    edit(MOD,"\tpublic function getBaseX(direction:Int, player:Int):Float\n\t{",
         """\tpublic function getBaseX(direction:Int, player:Int):Float
\t{
\t\t#if android
\t\t// legacy-android-note-layout-v1: four touch lanes align with equal screen quarters.
\t\tif (player == 0) return FlxG.width * (direction + 0.5) / keys;
\t\tif (player == 1) return FlxG.width * 0.035 + Note.swagWidth * 0.52 * (direction + 0.5);
\t\t#end""")
    edit(REVERSE,"\t\tif (ClientPrefs.downScroll) val = 1 - val;",
         """\t\t// legacy-android-note-layout-v1: locked player downscroll; opponent rises into compact upper row.
\t\tif (ClientPrefs.downScroll #if android && player != 1 #end) val = 1 - val;""")
    edit(REVERSE,"\t\tvar shift = MathUtil.scale(perc, 0, 1, 50, FlxG.height - 50 - Note.swagWidth);",
         """\t\t#if android
\t\t// Preserve each chart's offset/reverse effects relative to the new baseline.
\t\tvar shift = switch (player) {
\t\t\tcase 0: MathUtil.scale(perc, 0, 1, 50, FlxG.height * 0.86 - Note.swagWidth * .5);
\t\t\tcase 1: MathUtil.scale(perc, 0, 1, FlxG.height * 0.08 - Note.swagWidth * .5, FlxG.height - 50 - Note.swagWidth);
\t\t\tdefault: MathUtil.scale(perc, 0, 1, 50, FlxG.height - 50 - Note.swagWidth);
\t\t};
\t\t#else
\t\tvar shift = MathUtil.scale(perc, 0, 1, 50, FlxG.height - 50 - Note.swagWidth);
\t\t#end""")
    edit(SCALE,"\t\treturn scale;\n\t}", """\t\t#if android
\t\t// legacy-android-note-layout-v1: scale original notes/receptors/FX without changing timing.
\t\tfinal layoutScale:Float = player == 0 ? 1.35 : (player == 1 ? 0.48 : 1);
\t\tscale.x *= layoutScale;
\t\tif (!isSus) scale.y *= layoutScale;
\t\t#end
\t\treturn scale;
\t}""")
    if not check:
        for path,text in candidates.items():
            (source/path).write_text(text)
    return True

def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("source",type=Path)
    p.add_argument("--check",action="store_true",help="validate without modifying files")
    a=p.parse_args()
    try:
        changed=transform(a.source,a.check)
    except (OSError,ValueError) as ex:
        p.exit(1,f"Legacy layout: {ex}\n")
    print("Android Legacy note layout: "+("validated" if a.check else "applied") if changed else "Android Legacy note layout: already applied")
if __name__=="__main__": main()
LEGACY_GAMEPLAY_PY
python3 "$build/gameplay.py" "$source"
cat > "$build/warning.py" <<'LEGACY_WARNING_PY'
#!/usr/bin/env python3
"""Add a restrained Android warning choice highlight after applying touch.patch."""
import argparse
from pathlib import Path

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("source", type=Path, help="patched Legacy repository root")
args = parser.parse_args()
path = args.source / "source/funkin/states/FlashingState.hx"

replacements = (
    (
        "\tvar choices:Array<FlxText>=[];",
        """\tvar choices:Array<FlxText>=[];
\tvar enablePlate:flixel.FlxSprite;
\tvar disablePlate:flixel.FlxSprite;
\tfunction addFocusPlate(y:Int,height:Int):flixel.FlxSprite {
\t\tfinal width=Std.int(FlxG.width*.54);
\t\tfinal plate=new flixel.FlxSprite((FlxG.width-width)*.5,y);
\t\tplate.makeGraphic(width,height,0xFF54232D);
\t\tplate.scrollFactor.set();
\t\tplate.alpha=0;
\t\tadd(plate);
\t\treturn plate;
\t}""",
    ),
    (
        "\tfunction highlight(line:FlxText,active:Bool,dt:Float):Void {",
        "\tfunction highlight(line:FlxText,plate:flixel.FlxSprite,active:Bool,dt:Float):Void {",
    ),
    (
        "\t\tline.color=FlxColor.interpolate(line.color,active?0xFFE4DDD3:FlxColor.WHITE,t);",
        "\t\tplate.alpha=FlxMath.lerp(plate.alpha,active?1.0:0.0,t);",
    ),
    (
        "\t\tfinal chosen=enabled?enableText:disableText;",
        """\t\tfinal chosen=enabled?enableText:disableText;
\t\tfinal chosenPlate=enabled?enablePlate:disablePlate;
\t\tfinal otherPlate=enabled?disablePlate:enablePlate;
\t\tchosenPlate.alpha=1;
\t\totherPlate.alpha=0;
\t\tFlxTween.tween(chosenPlate,{alpha:0.0},0.29,{startDelay:0.12});""",
    ),
    (
        '\t\tenableText=addLine(339,"Tap to enable flashing lights",37);',
        '\t\tenablePlate=addFocusPlate(329,56);\n\t\tenableText=addLine(339,"Tap to enable flashing lights",37);',
    ),
    (
        '\t\tdisableText=addLine(398,"Tap to disable flashing lights",29);',
        '\t\tdisablePlate=addFocusPlate(391,48);\n\t\tdisableText=addLine(398,"Tap to disable flashing lights",29);',
    ),
    (
        "highlight(enableText,touchE",
        "highlight(enableText,enablePlate,touchE",
    ),
    (
        "highlight(disableText,touchD",
        "highlight(disableText,disablePlate,touchD",
    ),
)

src = path.read_text()
if all(src.count(new) == 1 for _, new in replacements):
    print("Legacy warning focus already patched")
else:
    for old, new in replacements:
        if src.count(old) != 1 or src.count(new):
            raise SystemExit(f"{path}: unexpected or partially patched warning source near {old!r}")
    for old, new in replacements:
        src = src.replace(old, new, 1)
    path.write_text(src)
    print("Legacy warning focus patched")
LEGACY_WARNING_PY
python3 "$build/warning.py" "$source"
cat > "$build/qa-messages.py" <<'LEGACY_QA_MESSAGES_PY'
#!/usr/bin/env python3
"""Add Android-only verification markers, not changes to gameplay."""
from pathlib import Path
import sys

states = Path(sys.argv[1]) / 'source/funkin/states'

def change(name, anchor, fragment, before=False):
    p = states / (name + '.hx')
    code = p.read_text()
    if code.count(anchor) != 1:
        raise SystemExit(f'Legacy QA marker anchor changed: {name}: {anchor!r}')
    p.write_text(code.replace(anchor, (fragment + anchor) if before else (anchor + fragment), 1))

def marker(line):
    return "\n\t\t#if android\n\t\t" + line + "\n\t\t#end"

change("TitleState", "\n\t\tscriptGroup.call('onCreatePost', []);", marker("trace('LegacyQA:title-ready');"))
change("MainMenuState", "\n\t\tscriptGroup.call('onCreatePost', []);", marker("trace('LegacyQA:main-ready');"))
change("StoryMenuState", "\n\t\tPlayState.SONG = Chart.fromSong(PlayState.storyMeta.playlist[0], PlayState.storyMeta.difficulty);", marker("trace('LegacyQA:story-chart:' + Paths.sanitize(PlayState.SONG.song));"))
change("FreeplayState", "\n\t\tfinal switchToCharter:Bool = (FlxG.keys.pressed.SHIFT && ClientPrefs.inDevMode);", marker("trace('LegacyQA:freeplay-chart:' + Paths.sanitize(PlayState.SONG.song));") + "\n", True)
change("PlayState", "\n\tfunction startSong():Void", "\n\t#if android\n\tvar legacyQAClockReported:Bool = false;\n\t#end\n", True)
change("PlayState", "\n\t\tcallHUDFunc(hud -> hud.onSongStart());", marker("trace('LegacyQA:song-start:' + (isStoryMode ? 'story' : 'freeplay') + ':' + Paths.sanitize(SONG.song));"))
change("PlayState", "\n\toverride public function update(elapsed:Float):Void\n\t{", marker("""if (!legacyQAClockReported && !startingSong && !paused && audio != null && audio.inst != null && audio.inst.time > 1000) {
            legacyQAClockReported = true;
            trace('LegacyQA:song-progress:' + (isStoryMode ? 'story' : 'freeplay') + ':' + Paths.sanitize(SONG.song));
        }"""))
LEGACY_QA_MESSAGES_PY
python3 "$build/qa-messages.py" "$source"
python3 - "$source" <<'LEGACY_PLATFORM_UI_PY'
from pathlib import Path
import sys

root = Path(sys.argv[1])
def once(path, needle, replacement):
    text = path.read_text()
    if text.count(needle) != 1: raise SystemExit('Legacy Android platform UI anchor mismatch: ' + str(path))
    path.write_text(text.replace(needle, replacement, 1))
once(root / 'Project.xml',
     '<window if="desktop" orientation="landscape" fullscreen="false" resizable="true" vsync="false"/>',
     '<window if="android" vsync="true" />\n\t<window if="desktop" orientation="landscape" fullscreen="false" resizable="true" vsync="false"/>'.replace('\n','\n').replace('\t','\t'))
once(root / 'source/funkin/states/PlayState.hx',
     '\t\tif ((controls.PAUSE #if android || pollLegacyLanes() #end) && startedCountdown && canPause)',
     '\t\t#if android\n\t\tfinal legacyPauseTap = pollLegacyLanes();\n\t\t#end\n\t\tif ((controls.PAUSE #if android || legacyPauseTap || funkin.input.Controls.legacyAndroidBack #end) && startedCountdown && canPause)')
LEGACY_PLATFORM_UI_PY
# Discover the original APK's week metadata even when no optional weekList.txt was shipped.
python3 - "$source" <<'LEGACY_WEEK_DISCOVERY_PY'
from pathlib import Path
import sys
src = Path(sys.argv[1]) / 'source/funkin'
def edit(path, anchor, replacement):
    p = src / path
    source = p.read_text()
    if source.count(anchor) != 1:
        raise SystemExit(f'Legacy packaged-week anchor changed: {path}: {anchor!r}')
    p.write_text(source.replace(anchor,replacement,1))
edit('data/WeekData.hx', '\t\tFreeplaySectionData.sort();', '''        #if android
        final legacyCore = Paths.getCorePath();
        for (directory in [legacyCore + 'data/weeks/', legacyCore + 'weeks/']) {
            if (!FunkinAssets.isDirectory(directory)) continue;
            final entries = FunkinAssets.readDirectory(directory);
            entries.sort(function(a, b) return a < b ? -1 : (a == b ? 0 : 1));
            for (entry in entries) {
                if (!entry.endsWith('.json')) continue;
                final path = Path.join([directory, entry]);
                if (!FunkinAssets.isDirectory(path))
                    addWeek(entry.withoutExtension(), path, legacyCore, 0, 1);
            }
        }
        trace('LegacyBoot:weeks:' + weeksList.join(',') + ':sections:' + FreeplaySectionData.freeplaySectionsList.length);
        #end
        FreeplaySectionData.sort();''')
edit('states/StoryMenuState.hx', '\t\tcurrentNode = node.id;', '''        currentNode = node.id;
        #if android
        trace('LegacyQA:story-node:' + currentNode);
        #end''')
edit('states/FreeplayState.hx', '\t\tFreeplaySectionData.sort();', '''        FreeplaySectionData.sort();
        #if android
        trace('LegacyBoot:freeplay:week-count:' + WeekData.weeksList.length + ':sections:' + FreeplaySectionData.freeplaySectionsList.length);
        #end''')
edit('states/FreeplayState.hx', '\t\tcurMonth += by;', '''        #if android
        if (weeks.length == 0) {
            trace('LegacyBoot:freeplay:no-sections');
            return;
        }
        #end
        curMonth += by;''')
edit('states/FreeplayState.hx', '\t\tprevSel = curSelect;', '''        #if android
        if (week_songs.length == 0) return;
        #end
        prevSel = curSelect;''')
edit('states/FreeplayState.hx', '\toverride function update(elapsed:Float)\n\t{', '''    override function update(elapsed:Float)
    {
        #if android
        if (weeks.length == 0) {
            super.update(elapsed);
            return;
        }
        #end''')
LEGACY_WEEK_DISCOVERY_PY
cat > "$build/cube-touch.py" <<'LEGACY_CUBE_TOUCH_PY'
#!/usr/bin/env python3
"""Add Cosmicube's native touch route after applying Legacy's pinned touch patch."""
from pathlib import Path
import sys

def once(text, old, new, label):
    if text.count(old) != 1:
        raise SystemExit(f"Cosmicube {label}: expected exactly one matching source anchor")
    return text.replace(old, new, 1)

def main(root):
    p = root / "source/funkin/states/CosmicubeSelectState.hx"
    q = root / "source/funkin/states/substates/CosmicubeSubState.hx"
    select, grid = p.read_text(), q.read_text()
    if "legacyCosmicubeLauncherTouch" in select or "legacyCosmicubeGridTouch" in grid:
        if "legacyCosmicubeLauncherTouch" in select and "legacyCosmicubeGridTouch" in grid:
            return
        raise SystemExit("Refusing to apply partial legacy Cosmicube touch changes")
    select = once(select, "\tvar looksie:Bool = true;", """\tvar looksie:Bool = true;
\t#if android
\tfinal legacyCosmicubeLauncherTouch = new funkin.input.mobile.MenuTouch();
\tvar legacyCosmicubeLauncherTouchPrior = false;
\t#end""", "launcher fields")
    select = once(select, "\toverride function update(elapsed:Float):Void\n\t{", """\toverride function update(elapsed:Float):Void
\t{
\t\tvar allowCubeMouse = true;
\t\t#if android
\t\tlegacyCosmicubeLauncherTouch.poll(elapsed);
\t\tfinal gesture = legacyCosmicubeLauncherTouch.gesture;
\t\tvar touchNow = gesture.active || gesture.tap;
\t\tfor (touch in FlxG.touches.list)
\t\t\tif (touch.pressed || touch.justPressed || touch.justReleased) touchNow = true;
\t\tallowCubeMouse = !touchNow && !legacyCosmicubeLauncherTouchPrior;
\t\tlegacyCosmicubeLauncherTouchPrior = touchNow;
\t\t#end""", "launcher input owner")
    for old, new, label in (
        ("if (FlxG.mouse.wheel != 0)", "if (allowCubeMouse && FlxG.mouse.wheel != 0)", "launcher wheel"),
        ("if (!lockMovement && FlxG.mouse.justPressed)", "if (!lockMovement && allowCubeMouse && FlxG.mouse.justPressed)", "launcher mouse card"),
        ("if (!lockMovement && card.selected && (FlxG.mouse.justMoved || FlxG.mouse.justPressed))",
         "if (!lockMovement && allowCubeMouse && card.selected && (FlxG.mouse.justMoved || FlxG.mouse.justPressed))", "launcher mouse button"),
    ):
        select = once(select, old, new, label)
    select = once(select, "\n\t\tsuper.update(elapsed);", """
\t\t#if android
\t\tif (!lockMovement && gesture.tap)
\t\t{
\t\t\tfor (i => card in cards.members)
\t\t\t{
\t\t\t\tfinal openDetails = legacyCosmicubeLauncherTouch.hit(card.looksie, card.looksie.camera);
\t\t\t\tfinal toggleActive = !openDetails && legacyCosmicubeLauncherTouch.hit(card.checkbox, card.checkbox.camera);
\t\t\t\tif (!openDetails && !toggleActive && !legacyCosmicubeLauncherTouch.hit(card.border, card.border.camera)) continue;
\t\t\t\tif (curSelect != i) select(i - curSelect);
\t\t\t\tif (openDetails || toggleActive)
\t\t\t\t{
\t\t\t\t\tselectLooksie(openDetails);
\t\t\t\t\taccept();
\t\t\t\t}
\t\t\t\tbreak;
\t\t\t}
\t\t}
\t\t#end
\t\tsuper.update(elapsed);""", "launcher touch reuse")
    grid = once(grid, "\tvar movedCubeDrag=false;", "\tvar movedCubeDrag=false;\n\tvar legacyCosmicubeGridTouch = false;", "grid touch state")
    grid = once(grid, "\t\tFlxG.mouse.getViewPosition(cubeCamera, mousePos);\n\t\t#if android", """
\t\tvar allowCubeMouse = true;
\t\tFlxG.mouse.getViewPosition(cubeCamera, mousePos);
\t\t#if android""".lstrip("\n"), "grid input owner")
    grid = once(grid, "\t\tfinal g=cubeTouch.gesture;\n", """\t\tfinal g=cubeTouch.gesture;
\t\tvar touchNow = g.active || g.tap;
\t\tfor (touch in FlxG.touches.list)
\t\t\tif (touch.pressed || touch.justPressed || touch.justReleased) touchNow = true;
\t\tallowCubeMouse = !touchNow && !legacyCosmicubeGridTouch;
\t\tlegacyCosmicubeGridTouch = touchNow;
\t\tif (!allowCubeMouse) dragging = dragged = false;
""", "grid touch ownership")
    for old, new, label in (
        ("if (FlxG.mouse.justPressed && FlxG.mouse.overlaps(menuBackButton, overlayCamera))",
         "if (allowCubeMouse && FlxG.mouse.justPressed && FlxG.mouse.overlaps(menuBackButton, overlayCamera))", "grid mouse back"),
        ("if (dragging || cubeFocus)", "if (allowCubeMouse && (dragging || cubeFocus))", "grid mouse drag"),
        ("controls.ACCEPT || (FlxG.mouse.justReleased && equipButton.alive",
         "controls.ACCEPT || (allowCubeMouse && FlxG.mouse.justReleased && equipButton.alive", "grid mouse equip"),
    ):
        grid = once(grid, old, new, label)
    p.write_text(select)
    q.write_text(grid)

if __name__ == "__main__":
    main(Path(sys.argv[1]))
LEGACY_CUBE_TOUCH_PY
python3 "$build/cube-touch.py" "$source"
# Android uses the full drawable surface and performs menu taps in the correct camera.
python3 - "$source" <<'LEGACY_FULLSCREEN_TOUCH_PY'
from pathlib import Path
import sys
root = Path(sys.argv[1])
def update(path, before, after):
    p = root / path
    raw = p.read_text()
    if raw.count(before) != 1:
        raise SystemExit(f'Legacy fullscreen/touch anchor changed: {path}')
    p.write_text(raw.replace(before, after, 1))

update('source/funkin/backend/FunkinRatioScaleMode.hx', '\t\tvar ratio:Float = width / height;', '''        #if android
        gameSize.set(Width, Height); // Fill the Android surface; retain logical chart dimensions below.
        #else
        var ratio:Float = width / height;''')
update('source/funkin/backend/FunkinRatioScaleMode.hx', '\t\t@:privateAccess {', '''        #end
        @:privateAccess {''')
update('source/funkin/input/mobile/MenuTouch.hx', '''        final p=FlxPoint.get(gesture.x,gesture.y);
        final result=object.overlapsPoint(p,true,cam==null?FlxG.camera:cam);'''.replace('        ', '\t\t'), '''        // Match the pinned FlxPointer.getWorldPosition conversion for this release.
        final c = cam == null ? FlxG.camera : cam;
        if (c == null || c.zoom <= 0) return false;
        final p = FlxPoint.get(
            Std.int((gesture.x - c.x) / c.zoom + c.viewMarginX) + c.scroll.x,
            Std.int((gesture.y - c.y) / c.zoom + c.viewMarginY) + c.scroll.y
        );
        final result = object.overlapsPoint(p, true, c);''')
update('source/funkin/states/FreeplayState.hx', '''\t\tif (ws_lock[curSelect])
\t\t{
\t\t\tif (s.lock == 'shop') localCurrency = s.currency;''', '''        if (ws_lock[curSelect])
        {
            #if android
            trace('LegacyQA:freeplay-locked:' + Paths.sanitize(s.songName));
            #end
            if (s.lock == 'shop') localCurrency = s.currency;''')
LEGACY_FULLSCREEN_TOUCH_PY

# QA-only overrides on the pinned source copy, not original data or save completion flags.
python3 - "$source" <<'LEGACY_UNLOCKED_MODES_PY'
from pathlib import Path
import sys

root = Path(sys.argv[1]) / 'source/funkin'
def one(text, before, after):
    if text.count(before) != 1:
        raise SystemExit(f'Legacy unlocked QA anchor changed: {before!r}')
    return text.replace(before, after, 1)

p = root / 'objects/menu/StoryNode.hx'
s = p.read_text()
anchor = "\t\tif (scriptResult == false || scriptResult == true) return scriptResult;"
s = one(s, anchor, """        #if (android && LEGACY_UNLOCKED_QA)
        return true;
        #else
""" + anchor)
anchor = "\t\treturn (meta != null ? (ClientPrefs.forceUnlock || !ProgressionUtil.weekIsLocked(meta.fileName)) : true);"
s = one(s, anchor, anchor + "\n        #end")
p.write_text(s)

p = root / 'states/FreeplayState.hx'
s = p.read_text()
anchor = '\t\t\tif (song.hideUntilDoubleTrouble && !ClientPrefs.doubletrouble) continue;'
s = one(s, anchor, '            #if !(android && LEGACY_UNLOCKED_QA)\n' + anchor + '\n            #end')
anchor = '\t\t\tif (ClientPrefs.checkoutUnlockedSongs.contains(song.songName) == isLocked)'
s = one(s, anchor, '            #if !(android && LEGACY_UNLOCKED_QA)\n' + anchor)
anchor = '\t\t\tMods.currentModDirectory = song.mod;'
s = one(s, anchor, '            #end\n' + anchor)
anchor = '\t\tif (localWeeks.contains(song.songName)) return false; // we can probably merge these two returns'
s = one(s, anchor, '        #if (android && LEGACY_UNLOCKED_QA)\n        return false;\n        #else\n' + anchor)
anchor = '\t\treturn false;\n\t}\n\t\n\tpublic function unlockAnim'
s = one(s, anchor, '\t\treturn false;\n        #end\n\t}\n\t\n\tpublic function unlockAnim')
p.write_text(s)
LEGACY_UNLOCKED_MODES_PY
cp "$source/source/funkin/input/mobile/"{LaneInput,GestureCore}.hx "$build/tests/funkin/input/mobile/"
cp "$source/tests/LegacyTouchTest.hx" "$build/tests/"
(cd "$build/tests"; haxe -cp . -main LegacyTouchTest --interp) | tee "$root/legacy-evidence/touch-tests.txt"
# Hxpkg could not resolve Legacy's pinned hxcpp fork commit on the runner.
# Fetch exactly the upstream dependency pin, not the fork's current branch.
hxcpp_pin=bfe01edc20cdc54fe7f54f1f2124b8959646144c
export HAXELIB_PATH="$build/tools"
resolve_legacy_lib() {
 local name="$1" result path
 if ! result="$(haxelib libpath "$name")"; then
  printf "::error::haxelib libpath failed for Legacy library %s\n" "$name" >&2
  return 1
 fi
 path="${result%%$'\n'*}"
 if [[ -z "$path" || ! -d "$path" ]]; then
  printf "::error::Legacy library %s is missing from %s (active Haxelib repository: %s)\n" "$name" "$PWD" "$(haxelib config 2>/dev/null || true)" >&2
  return 1
 fi
 realpath -e -- "$path"
}
lime_pin=6421de16b9dfa4fb55c19f12db65d392a57585c8
mkdir -p "$build"/{hxcpp-pinned,hxpkg-deps} "$HAXELIB_PATH/lime-pinned"
python3 - "$source/.hxpkg" "$build/hxpkg-deps/.hxpkg" "$hxcpp_pin" "$lime_pin" <<'PY'
import json,sys
from pathlib import Path
src,dst,hxcpp_pin,lime_pin=sys.argv[1:]
profiles=json.loads(Path(src).read_text())
pins={'hxcpp': hxcpp_pin, 'lime': lime_pin}
for name,pin in pins.items():
    matches=[p for group in profiles for p in group['pkgs'] if p['name']==name]
    if len(matches)!=1 or matches[0].get('branch')!=pin or matches[0].get('link')!=f'https://github.com/FunkinCrew/{name}':
        raise SystemExit(f'Unexpected upstream {name} pin')
for group in profiles:
    group['pkgs']=[p for p in group['pkgs'] if p['name'] not in pins]
Path(dst).write_text(json.dumps(profiles))
PY
git -C "$build/hxcpp-pinned" init -q
git -C "$build/hxcpp-pinned" fetch --depth 1 https://github.com/FunkinCrew/hxcpp.git "$hxcpp_pin"
git -C "$build/hxcpp-pinned" checkout -q --detach FETCH_HEAD
test "$(git -C "$build/hxcpp-pinned" rev-parse HEAD)" = "$hxcpp_pin"
haxelib dev hxcpp "$build/hxcpp-pinned"
hxdir="$(resolve_legacy_lib hxcpp)"
[[ "$hxdir" == "$(realpath -e -- "$build/hxcpp-pinned")" ]] || { echo "::error::Unexpected Legacy hxcpp path: $hxdir"; exit 1; }
(cd "$build/hxcpp-pinned/tools/hxcpp"; haxe compile.hxml)
test -s "$build/hxcpp-pinned/hxcpp.n"
printf 'Verified and compiled exact Legacy hxcpp pin %s\n' "$hxcpp_pin" | tee "$root/legacy-evidence/hxcpp-pin.txt"
export ANDROID_NDK_ROOT="$ANDROID_HOME/ndk/27.2.12479018" ANDROID_SDK="$ANDROID_HOME" ANDROID_SETUP=true
export HXCPP_COMPILE_THREADS=4 HXCPP_EXIT_ON_ERROR=1
sdk_tool="$(find "$ANDROID_HOME/cmdline-tools" -type f -path '*/bin/sdkmanager' | sort -V | tail -1)"
[[ -x "$sdk_tool" ]] || { echo "::error::Android SDK command-line tools (sdkmanager) were not found under ANDROID_HOME"; exit 127; }
"$sdk_tool" 'ndk;27.2.12479018' 'build-tools;36.0.0' 'platforms;android-35'
cd "$source"
# Avoid haxelib's implicit recursive Lime clone, which gave no progress after hxvlc.
export GIT_TERMINAL_PROMPT=0
git_limit() {
  timeout -k 15s "$1" env GIT_TERMINAL_PROMPT=0 git -c http.lowSpeedLimit=1024 -c http.lowSpeedTime=60 "${@:2}"
}
lime_checkout="$HAXELIB_PATH/lime-pinned"
git -C "$lime_checkout" init -q
git -C "$lime_checkout" remote add origin https://github.com/FunkinCrew/lime.git
echo "Fetching exact Legacy Lime pin $lime_pin (no submodules yet)"
for attempt in 1 2; do
  if git_limit 150s -C "$lime_checkout" fetch --progress --depth 1 --no-tags --no-recurse-submodules origin "$lime_pin"; then break; fi
  if [[ "$attempt" == 2 ]]; then echo '::error::Pinned Lime checkout failed twice'; exit 1; fi
done
git -C "$lime_checkout" checkout -q --detach FETCH_HEAD
test "$(git -C "$lime_checkout" rev-parse HEAD)" = "$lime_pin"
haxelib dev lime "$lime_checkout"
printf 'Verified pinned Lime checkout: %s\n' "$lime_pin"
timeout -k 15s 2m haxelib install hxpkg 1.6.2 --quiet
echo 'Installing remaining Legacy Haxe packages (10-minute limit)'
# Use the same per-run library repository from both sibling directories.
if ! (cd "$build/hxpkg-deps"; timeout -k 15s 10m haxelib run hxpkg install --global) 2>&1 | tee "$root/legacy-evidence/libraries.txt"; then
  echo '::error::Legacy Haxe dependency installation failed or reached its 10-minute limit'
  exit 1
fi
hxdir="$(resolve_legacy_lib hxcpp)"
[[ "$hxdir" == "$(realpath -e -- "$build/hxcpp-pinned")" ]] || { echo "::error::Unexpected Legacy hxcpp path: $hxdir"; exit 1; }
haxelib install hxp 1.3.0 --quiet
haxelib install format 3.8.0 --quiet
haxelib install tink_core 1.26.0 --quiet
# The pinned FunkinCrew Lime fork uses symbols that are absent from stock Lime's native binaries.
# Resolve runtime libraries from the actual engine checkout before invoking Lime.
librepo="$(realpath "$HAXELIB_PATH")"
printf "Legacy Haxelib repository: %s\n" "$(haxelib config)"
limedir="$(resolve_legacy_lib lime)"
openfldir="$(resolve_legacy_lib openfl)"
hxvlcdir="$(resolve_legacy_lib hxvlc)"
hxdir="$(resolve_legacy_lib hxcpp)"
for dep in "$limedir" "$openfldir" "$hxvlcdir"; do
 [[ "$dep" == "$librepo/"* ]] || { echo "::error::Unexpected Legacy dependency path: $dep"; exit 1; }
done
[[ "$hxdir" == "$(realpath "$build/hxcpp-pinned")" ]] || { echo "::error::Unexpected Legacy hxcpp path: $hxdir"; exit 1; }
test "$(git -C "$hxdir" rev-parse HEAD)" = "$hxcpp_pin"
printf "Legacy libraries resolved: Lime=%s OpenFL=%s hxvlc=%s hxcpp=%s\n" "$limedir" "$openfldir" "$hxvlcdir" "$hxdir" | tee "$root/legacy-evidence/library-paths.txt"
[[ "$limedir" == "$(realpath -e -- "$lime_checkout")" ]]
test "$(git -C "$limedir" rev-parse HEAD)" = "$lime_pin"
# GitLab's Cairo clone stalled here. Use read-only mirrors with the same gitlink
# objects; the post-checkout validation below rejects any different revision.
git -C "$limedir" submodule init -- project/lib/cairo project/lib/pixman
git -C "$limedir" config submodule.project/lib/cairo.url https://github.com/sailfishos-mirror/cairo.git
git -C "$limedir" config submodule.project/lib/pixman.url https://github.com/sailfishos-mirror/pixman.git
echo 'Fetching pinned Lime native submodules (8-minute limit, progress enabled)'
if ! git_limit 8m -C "$limedir" submodule update --init --recursive --depth 1 --jobs 4 --progress; then
  echo '::error::Pinned Lime submodule checkout failed or timed out; see the Git paths above'
  exit 1
fi
git -C "$limedir" submodule status --recursive | tee "$root/legacy-evidence/lime-submodules.txt"
if grep -Eq '^[-+U]' "$root/legacy-evidence/lime-submodules.txt"; then
  echo '::error::A Lime submodule is missing or not at its pinned revision'
  exit 1
fi
echo 'Pinned Lime native submodules ready'
test -s "$hxdir/hxcpp.n"
if [[ ! -s "$limedir/ndll/Android/liblime-64.so" ]]; then
 (cd "$limedir"; haxelib run lime rebuild android -eval -nocffi -nocolor -release -arm64 -D HXCPP_ARM64)
fi
# Generate Android source only. Package it directly with Android SDK tools, without Gradle.
haxelib run lime update Project.xml android -eval -nocffi -release -arm64 -D HXCPP_ARM64 2>&1 | tee "$root/legacy-evidence/lime-update.txt"
target=export/release/android
a="$target/bin/app/src/main"
python3 "$build/nav.py" android "$a"
w="$build/apk-package"
tools="$ANDROID_HOME/build-tools/36.0.0"
platform="$ANDROID_HOME/platforms/android-35/android.jar"
mkdir -p "$w"/{java,classes,dex} "$root/legacy-output"
python3 - "$a/AndroidManifest.xml" "$a/java" "$w/AndroidManifest.xml" <<'PY'
import re, sys, xml.etree.ElementTree as E
from pathlib import Path
src, java, dst = map(Path, sys.argv[1:])
expected = 'io.vsimpostor.legacy.qa.unlocked'
ns = 'http://schemas.android.com/apk/res/android'
def attr(key): return '{'+ns+'}'+key
E.register_namespace('android', ns)
doc = E.parse(src)
root = doc.getroot()
files = list(java.rglob('MainActivity.java'))
if len(files) != 1:
    raise SystemExit(f'Expected one generated MainActivity.java, found {len(files)}')
names = re.findall(r'(?m)^[ \t]*package[ \t]+([\w.]+)[ \t]*;', files[0].read_text(encoding='utf-8'))
actual = root.get('package')
print(f'Legacy package preflight: manifest={actual!r}, Java={names!r}, expected={expected!r}', flush=True)
if root.tag != 'manifest' or names != [expected] or actual not in (None, '', expected):
    raise SystemExit('Generated Legacy manifest/Java package mismatch')
app = root.find('application')
if app is None:
    raise SystemExit('Generated Legacy manifest has no application')
matches = [a for a in app.findall('activity') if a.get(attr('name')) in ('MainActivity','.MainActivity',expected+'.MainActivity')]
if len(matches) != 1:
    raise SystemExit('Expected one matching MainActivity in generated Legacy manifest')
root.set('package', expected)
matches[0].set(attr('name'), expected+'.MainActivity')
root.set(attr('versionCode'), '10109')
root.set(attr('versionName'), '1.1.3-android-qa7-unlocked')
app.set(attr('extractNativeLibs'), 'true')
doc.write(dst,encoding='utf-8',xml_declaration=True)
PY
test -f "$target/haxe/release.hxml"
haxe "$target/haxe/release.hxml" -D android -D PLATFORM=android-28 -D HXCPP_ARM64 -D LEGACY_UNLOCKED_QA 2>&1 | tee "$root/legacy-evidence/haxe.txt"
(
 cd "$target/obj"
 haxelib run hxcpp Build.xml -options "$PWD/Options.txt" -Dandroid -DPLATFORM=android-28 -DHXCPP_ARM64 2>&1 | tee "$root/legacy-evidence/native.txt"
)
app="$(find "$target/obj" -type f -name libApplicationMain-64.so -print -quit)"
test -s "$app"
ndk="$ANDROID_NDK_ROOT/toolchains/llvm/prebuilt/linux-x86_64/bin"
"$ndk/llvm-strip" --strip-unneeded -o "$w/libApplicationMain.so" "$app"
"$tools/aapt2" compile --dir "$a/res" -o "$w/resources.zip"
"$tools/aapt2" link -I "$platform" --manifest "$w/AndroidManifest.xml" --min-sdk-version 28 --target-sdk-version 34 --java "$w/java" -o "$w/unsigned.apk" "$w/resources.zip"
find "$a/java" "$target/bin/deps/extension-api/src/main/java" "$w/java" -type f -name '*.java' -print > "$w/sources.txt"
javac -encoding UTF-8 -source 8 -target 8 -classpath "$platform" -d "$w/classes" @"$w/sources.txt"
jar --create --file "$w/classes.jar" -C "$w/classes" .
"$tools/d8" --lib "$platform" --min-api 28 --output "$w/dex" "$w/classes.jar"
vlc="$hxvlcdir/project/vlc/lib/Android"
python3 - "$a" "$w" "$limedir" "$vlc" <<'PY'
import hashlib,sys,zipfile
from pathlib import Path
a,w,lime,vlc=map(Path,sys.argv[1:])
libs={'libApplicationMain.so':w/'libApplicationMain.so','liblime.so':lime/'ndll/Android/liblime-64.so','libvlc.so':vlc/'libvlc-64.so','libc++_shared.so':vlc/'libc++_shared-64.so'}
with zipfile.ZipFile(w/'unsigned.apk','a',allowZip64=False,compresslevel=4) as z:
    dex=sorted((w/'dex').glob('classes*.dex'))
    assert dex
    for p in dex: z.write(p,p.name,zipfile.ZIP_DEFLATED)
    for name,p in libs.items():
        with p.open('rb') as f: assert f.read(20)[18:20] == bytes([183,0]), p
        z.write(p,'lib/arm64-v8a/'+name,zipfile.ZIP_STORED)
    for f in sorted((a/'assets').rglob('*')):
        if f.is_file():
            name=f.relative_to(a).as_posix()
            compression=zipfile.ZIP_STORED if f.suffix.lower() in {'.mp4','.ogg','.png','.jpg','.jpeg','.mp3','.webp'} else zipfile.ZIP_DEFLATED
            z.write(f,name,compression)
    counts={'.mp4':0,'.ogg':0}
    originals=Path('assets/legacy')
    for f in sorted(originals.rglob('*')):
        suffix=f.suffix.lower()
        if not f.is_file() or suffix not in counts: continue
        name='assets/assets/'+f.relative_to(originals).as_posix()
        with z.open(name) as packaged,f.open('rb') as upstream:
            assert hashlib.file_digest(packaged,'sha256').digest()==hashlib.file_digest(upstream,'sha256').digest(),name
        counts[suffix]+=1
    assert counts['.mp4']>=20 and counts['.ogg']>=100,counts
    print('Original asset bytes verified:',counts)
PY
"$tools/zipalign" -P 16 -f 4 "$w/unsigned.apk" "$w/aligned.apk"
rm "$w/unsigned.apk"
out="$root/legacy-output/VS-Impostor-Legacy-Unlocked-QA-Android-arm64.apk"
umask 077
export pass="$(openssl rand -hex 24)"
key="$w/private-qa.p12"
keytool -genkeypair -keystore "$key" -storetype PKCS12 -storepass:env pass -alias legacyqa -keyalg RSA -keysize 2048 -validity 7 -dname 'CN=Legacy Android Private QA'
"$tools/apksigner" sign --ks "$key" --ks-pass env:pass --ks-key-alias legacyqa --v4-signing-enabled false --alignment-preserved true --out "$out" "$w/aligned.apk"
rm "$key" "$w/aligned.apk"; unset pass
"$tools/apksigner" verify --verbose --print-certs "$out" | tee "$root/legacy-evidence/signature.txt"
"$tools/zipalign" -c -P 16 4 "$out"
"$tools/aapt2" dump badging "$out" | tee "$root/legacy-evidence/badging.txt"
grep -F "package: name='io.vsimpostor.legacy.qa.unlocked'" "$root/legacy-evidence/badging.txt" >/dev/null || { echo '::error::Unexpected signed APK package'; exit 1; }
grep -F "launchable-activity: name='io.vsimpostor.legacy.qa.unlocked.MainActivity'" "$root/legacy-evidence/badging.txt" >/dev/null || { echo '::error::Unexpected signed APK launch activity'; exit 1; }
(cd "$root/legacy-output"; sha256sum *.apk | tee SHA256.txt)
python3 "$root/legacy-android/qa/audit-apk-assets.py" "$out" | tee "$root/legacy-evidence/startup-assets.txt"

# Verify the signed APK can supply the original week, section and song metadata.
python3 - "$out" <<'LEGACY_WEEK_APK_AUDIT_PY'
from pathlib import Path
from zipfile import ZipFile
import hashlib, sys

keys = ('data/weeks/week1.json', 'data/weeks/freeplay/story.json', 'songs/sussus-moogus/data/normal.json')
with ZipFile(sys.argv[1]) as apk:
    for name in keys:
        packed = apk.read('assets/assets/' + name)
        original = (Path('assets/legacy') / name).read_bytes()
        if not packed or hashlib.sha256(packed).digest() != hashlib.sha256(original).digest():
            raise SystemExit(f'Original Legacy metadata changed: {name}')
        print('Verified original packaged metadata:', name)
LEGACY_WEEK_APK_AUDIT_PY
