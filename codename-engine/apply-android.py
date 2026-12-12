#!/usr/bin/env python3
"""Prepares Codename Engine's own mobile branch (al-mobile) for this build.

The engine developers' al-mobile branch already holds the Android port: touch
hitboxes and buttons, Android storage, the back button and a Java activity.
It was built against library changes that are not published, so a few
edits make it compile with the pinned public forks. The rest sets this
build's package id, launcher icons and signing key.

Every edit must match exactly once, so a pin change that moves upstream code
fails loudly instead of silently producing a different build.

Usage: apply-android.py <engine checkout> <package id> <build id> [keystore props]
"""
import shutil
import sys
from pathlib import Path
from xml.sax.saxutils import quoteattr

engine = Path(sys.argv[1])
package = sys.argv[2]
build_id = sys.argv[3]
keystore = sys.argv[4] if len(sys.argv) > 4 else None
here = Path(__file__).resolve().parent


def edit(rel, old, new):
    path = engine / rel
    text = path.read_text()
    count = text.count(old)
    if count != 1:
        sys.exit(f"{rel}: expected exactly one match, found {count}:\n{old}")
    path.write_text(text.replace(old, new))


# 1. hscript-improved now asks the engine's hscript.Config for isBlocked
#    (added on the engine's main branch after al-mobile forked).
edit("source/hscript/Config.hx",
     "\tpublic static final IMPORT_BLACKLIST:Array<String> = [\n\t\t\n\t];\n",
     "\tpublic static final IMPORT_BLACKLIST:Array<String> = [\n\t\t\n\t];\n\n"
     "\tpublic static function isBlocked(className:String):Bool {\n"
     "\t\tfor (blocked in IMPORT_BLACKLIST)\n"
     "\t\t\tif (className == blocked || StringTools.startsWith(className, blocked + \".\"))\n"
     "\t\t\t\treturn true;\n\t\treturn false;\n\t}\n")

# 2. hscript-improved's import callback gained a third argument.
edit("source/funkin/backend/scripting/HScript.hx",
     "private function importFailedCallback(cl:Array<String>, ?asName:String):Bool {",
     "private function importFailedCallback(cl:Array<String>, ?asName:String, ?isUsing:Bool):Bool {")

# 3. Shader.__lastProgramError exists only in an unpublished OpenFL change.
edit("source/funkin/mobile/BootStatus.hx",
     "var shaderError:String = @:privateAccess openfl.display.Shader.__lastProgramError;",
     "var shaderError:String = null;")

# 4. The engine no longer uses the format library, and with it defined the
#    pinned Lime's Image.hx compiles a code path that lacks its imports.
edit("project.xml", '\t<haxelib name="format" unless="STRIPPED_COMPILE"/>\n', "")

# 5. SDL3's Java code (in the pinned Lime) calls Display.getHighestHdrSdrRatio,
#    an API 36 method, and Lime compiles against the target SDK.
edit("project.xml",
     '<android minimum-sdk-version="24" target-sdk-version="35" />',
     '<android minimum-sdk-version="24" target-sdk-version="36" />')

# 6. On-phone crash reporter (android-java/): after a crash, the next launch
#    shows the log with Copy and Share buttons, for testers without a computer.
shutil.copytree(here / "android-java", engine / "android/src", dirs_exist_ok=True)

# 7. Mobile play, from tester feedback on build r5.
#    a) Wide screen: "Fill The Screen" widens the game to the phone's shape
#       (e.g. 1600x720 on 20:9) instead of zooming in and cropping. On by default.
edit("source/funkin/backend/system/FunkinRatioScaleMode.hx",
     "\t\t#if android\n\t\tsuper.updateGameSize(Width, Height);\n\t\t#else",
     "\t\t#if android\n"
     "\t\tvar wide:Int = fillScreen ? Std.int(Math.max(width, Math.round(height * Width / Height))) : width;\n"
     "\t\t@:privateAccess {\n"
     "\t\t\tif (FlxG.width != wide || FlxG.height != height) {\n"
     "\t\t\t\tfor (c in FlxG.cameras.list)\n"
     "\t\t\t\t\tif (c.width == FlxG.width && c.height == FlxG.height) { c.width = wide; c.height = height; }\n"
     "\t\t\t\tFlxG.width = wide;\n"
     "\t\t\t\tFlxG.height = height;\n"
     "\t\t\t}\n"
     "\t\t}\n"
     "\t\tvar zoom = fillScreen;\n"
     "\t\tfillScreen = false; // letterbox maths on the widened size: no crop, no bars\n"
     "\t\tsuper.updateGameSize(Width, Height);\n"
     "\t\tfillScreen = zoom;\n"
     "\t\t#else")
edit("source/funkin/options/Options.hx",
     "\tpublic static var touchFillScreen:Bool = false;\n",
     "\tpublic static var touchFillScreen:Bool = #if mobile true #else false #end;\n"
     "\tpublic static var touchAutoFramerate:Bool = #if mobile true #else false #end;\n"
     "\tpublic static var touchDefaultsV2:Bool = false; // moves older saves to the new mobile defaults once\n")
edit("source/funkin/options/Options.hx",
     '\tpublic static var touchSongLayout:String = "hitbox";\n',
     '\tpublic static var touchSongLayout:String = "buttons";\n')
edit("source/funkin/options/Options.hx",
     "\t\tif (touchSongLayout != \"hitbox\" && touchSongLayout != \"buttons\"",
     "\t\t#if mobile\n\t\tif (!touchDefaultsV2) {\n\t\t\ttouchSongLayout = \"buttons\";\n\t\t\ttouchFillScreen = true;\n"
     "\t\t\ttouchAutoFramerate = true;\n\t\t\ttouchDefaultsV2 = true;\n\t\t}\n\t\t#end\n"
     "\t\tif (touchSongLayout != \"hitbox\" && touchSongLayout != \"buttons\"")

#    b) Auto framerate: follow the screen's fastest refresh rate (the Java side
#       asks Android for that display mode).
edit("source/funkin/options/Options.hx",
     "\t\tvar _framerate = framerate;\n",
     "\t\tvar _framerate = framerate;\n"
     "\t\t#if android\n"
     "\t\tif (touchAutoFramerate) {\n"
     "\t\t\ttry {\n"
     "\t\t\t\tvar rate:Int = lime.system.JNI.createStaticMethod(\"io/androidgameports/crash/HighRefresh\", \"maxRefreshRate\", \"()I\")();\n"
     "\t\t\t\tif (rate >= 30 && rate <= maxFrameRate) _framerate = rate;\n"
     "\t\t\t} catch (e:Dynamic) {}\n"
     "\t\t}\n"
     "\t\t#end\n")
edit("source/funkin/options/categories/MobileOptions.hx",
     "\t\tadd(new Checkbox(getNameID('fillScreen'), getDescID('fillScreen'), 'touchFillScreen', () -> Options.applySettings()));\n",
     "\t\tadd(new Checkbox(getNameID('fillScreen'), getDescID('fillScreen'), 'touchFillScreen', () -> Options.applySettings()));\n"
     "\t\tadd(new Checkbox(getNameID('autoFramerate'), getDescID('autoFramerate'), 'touchAutoFramerate', () -> Options.applySettings()));\n")
edit("assets/languages/en/Options.xml",
     '\t\t<str id="fillScreen-name">Fill The Screen</str>\n'
     '\t\t<str id="fillScreen-desc">If checked, the game fills the phone screen. Can crop the top and bottom.</str>\n',
     '\t\t<str id="fillScreen-name">Fill The Screen</str>\n'
     '\t\t<str id="fillScreen-desc">If checked, the game widens to fill the phone screen, with no black bars and nothing cropped.</str>\n\n'
     '\t\t<str id="autoFramerate-name">Auto Framerate</str>\n'
     '\t\t<str id="autoFramerate-desc">If checked, the framerate follows your screen\'s refresh rate (for example 90 or 120 Hz).</str>\n')

#    c) V-Slice style "Buttons" layout: your arrows in two pairs at the bottom,
#       the opponent's small in the top-left, health bar at the top.
edit("source/funkin/game/PlayState.hx",
     "\t\tif (buttons || middle) {\n"
     "\t\t\tfor (line in strumLines) if (line != null && line != player) {\n"
     "\t\t\t\tline.visible = false;\n"
     "\t\t\t\tif (line.notes != null) line.notes.visible = false;\n"
     "\t\t\t}\n"
     "\t\t}\n",
     "\t\tif (buttons || middle) {\n"
     "\t\t\tfor (line in strumLines) if (line != null && line != player) {\n"
     "\t\t\t\tline.visible = buttons && !middle; // V-Slice: small opponent arrows top-left\n"
     "\t\t\t\tif (line.notes != null) line.notes.visible = false;\n"
     "\t\t\t\tif (buttons && !middle) {\n"
     "\t\t\t\t\tvar small = Flags.DEFAULT_NOTE_SCALE * (line.strumScale <= 0 ? 1 : line.strumScale) * 0.42;\n"
     "\t\t\t\t\tfor (i => s in line.members) if (s != null) {\n"
     "\t\t\t\t\t\tif (Math.abs(s.scale.x - small) > 0.001) { s.scale.set(small, small); s.updateHitbox(); }\n"
     "\t\t\t\t\t\ts.x = 24 + i * Note.swagWidth * 0.45;\n"
     "\t\t\t\t\t\ts.y = 24;\n"
     "\t\t\t\t\t\tif (camHUD != null) s.cameras = [camHUD];\n"
     "\t\t\t\t\t}\n"
     "\t\t\t\t}\n"
     "\t\t\t}\n"
     "\t\t}\n"
     "\t\tif (buttons && Options.touchButtonScroll != \"upscroll\" && !__touchHudMoved && healthBarBG != null) {\n"
     "\t\t\t__touchHudMoved = true; // once, so scripts can still move the HUD afterwards\n"
     "\t\t\tvar dy = FlxG.height * 0.06 - healthBarBG.y;\n"
     "\t\t\tfor (e in [healthBarBG, healthBar, iconP1, iconP2, scoreTxt, missesTxt, accuracyTxt]) if (e != null) e.y += dy;\n"
     "\t\t}\n")
edit("source/funkin/game/PlayState.hx",
     "\tfunction updateTouchStrums() {\n",
     "\tvar __touchHudMoved:Bool = false;\n\tfunction updateTouchStrums() {\n")
edit("source/funkin/game/PlayState.hx",
     "\t\tif (buttons && !middle) {\n"
     "\t\t\tvar margin = 18.0;\n"
     "\t\t\tgap = count > 1 ? (FlxG.width - margin * 2 - w) / (count - 1) : 0.0;\n"
     "\t\t\tx = margin;\n"
     "\t\t} else {",
     "\t\tvar spots:Array<Float> = buttons && !middle && count == 4 ? [0.2, 0.36, 0.64, 0.8] : null; // V-Slice pairs\n"
     "\t\tif (buttons && !middle) {\n"
     "\t\t\tvar margin = 18.0;\n"
     "\t\t\tgap = count > 1 ? (FlxG.width - margin * 2 - w) / (count - 1) : 0.0;\n"
     "\t\t\tx = margin;\n"
     "\t\t} else {")
edit("source/funkin/game/PlayState.hx",
     "\t\t\tstrum.x = x + gap * i;\n",
     "\t\t\tstrum.x = spots != null ? FlxG.width * spots[i] - w * 0.5 : x + gap * i;\n")

#    d) Freeplay: on a phone the finger is also the mouse, so hovering selected
#       whichever song was under a swipe. Use taps: tap a song to select it,
#       tap the selected song to play it.
edit("source/funkin/menus/FreeplayState.hx",
     "\t\t\tif (grpSongs != null) {\n"
     "\t\t\t\tfor (index => sprite in grpSongs.members) {\n"
     "\t\t\t\t\tif (curSelected != index && FlxG.mouse.overlaps(sprite)) {\n",
     "\t\t\t#if mobile\n"
     "\t\t\tif (grpSongs != null && TouchNav.pointerJustPressed()) {\n"
     "\t\t\t\tfor (index => sprite in grpSongs.members) {\n"
     "\t\t\t\t\tif (curSelected != index && sprite != null && TouchNav.hits(sprite)) {\n"
     "\t\t\t\t\t\tchangeSelection(index - curSelected);\n"
     "\t\t\t\t\t\tselectedAnotherSong = true;\n"
     "\t\t\t\t\t\tbreak;\n"
     "\t\t\t\t\t}\n"
     "\t\t\t\t}\n"
     "\t\t\t}\n"
     "\t\t\t#else\n"
     "\t\t\tif (grpSongs != null) {\n"
     "\t\t\t\tfor (index => sprite in grpSongs.members) {\n"
     "\t\t\t\t\tif (curSelected != index && FlxG.mouse.overlaps(sprite)) {\n")
edit("source/funkin/menus/FreeplayState.hx",
     "\t\t\tif (TouchNav.justHit(diffText)) changeDiff(1);\n",
     "\t\t\t#end\n\n\t\t\tif (TouchNav.justHit(diffText)) changeDiff(1);\n")
edit("source/funkin/menus/FreeplayState.hx",
     "\t\tif ((controls.ACCEPT || (!selectedAnotherSong && FlxG.mouse.justPressed && grpSongs?.members[curSelected] != null\n"
     "\t\t\t&& FlxG.mouse.overlaps(grpSongs.members[curSelected]))))\n",
     "\t\t#if mobile\n"
     "\t\tif (canSelect && (controls.ACCEPT || (!selectedAnotherSong && grpSongs?.members[curSelected] != null\n"
     "\t\t\t&& TouchNav.hits(grpSongs.members[curSelected]))))\n"
     "\t\t#else\n"
     "\t\tif ((controls.ACCEPT || (!selectedAnotherSong && FlxG.mouse.justPressed && grpSongs?.members[curSelected] != null\n"
     "\t\t\t&& FlxG.mouse.overlaps(grpSongs.members[curSelected]))))\n"
     "\t\t#end\n")

#    e) Touch buttons: no confirm button at the top of menus (tap items instead),
#       a Space button bottom-right in songs (mods use it for dodges), and an
#       Editors button in the main menu (opens the editor list, like key 7).
for case in ("HITBOX:\n\t\t\t\tfor (i in 0...4) addLane(i);\n",
             "BUTTONS:\n\t\t\t\tfor (i in 0...songButtons()) addButton(i);\n",
             "ARROWS | DPAD:\n\t\t\t\tfor (i in 0...4) addPad(i);\n"):
    edit("source/funkin/mobile/TouchControls.hx",
         "\t\t\tcase " + case + "\t\t\t\taddAction(\"pause\");\n",
         "\t\t\tcase " + case + "\t\t\t\taddAction(\"pause\");\n\t\t\t\taddAction(\"space\");\n")
edit("source/funkin/mobile/TouchControls.hx",
     "\t\t\t\tif (!cutsceneUp() || dialogueUp()) addAction(\"ok\"); // confirm was covering pause\n",
     "\t\t\t\tif (dialogueUp()) addAction(\"ok\"); // menus: tap the items instead\n"
     "\t\t\t\tif (withTab) addAction(\"editors\");\n")
edit("source/funkin/mobile/TouchControls.hx",
     "\t\t\t\t\tif (widget.id == \"back\") widget.setPosition(screenLeft + inset, screenTop + inset);\n",
     "\t\t\t\t\tif (widget.id == \"back\") widget.setPosition(screenLeft + inset, screenTop + inset);\n"
     "\t\t\t\t\telse if (widget.id == \"space\") widget.setPosition(right - inset - widget.w, screenTop + screenHeight - inset - widget.h);\n")
edit("source/funkin/mobile/TouchControls.hx",
     "\t\t\tcase \"mods\": MobileGamepad.firstKey(Options.P1_SWITCHMOD, FlxKey.TAB);\n",
     "\t\t\tcase \"mods\": MobileGamepad.firstKey(Options.P1_SWITCHMOD, FlxKey.TAB);\n"
     "\t\t\tcase \"space\": FlxKey.SPACE;\n"
     "\t\t\tcase \"editors\": MobileGamepad.firstKey(Options.P1_DEV_ACCESS, FlxKey.SEVEN);\n")
edit("source/funkin/mobile/TouchControls.hx",
     "\t\t\tcase \"ok\":\n\t\t\t\tvar s = size * 0.2;\n",
     "\t\t\tcase \"space\": // a space bar\n"
     "\t\t\t\tg.lineStyle(stroke, 0xFFFFFF, 1, false, LineScaleMode.NORMAL, CapsStyle.ROUND, JointStyle.ROUND);\n"
     "\t\t\t\tg.moveTo(c - size * 0.22, c - size * 0.06);\n"
     "\t\t\t\tg.lineTo(c - size * 0.22, c + size * 0.08);\n"
     "\t\t\t\tg.lineTo(c + size * 0.22, c + size * 0.08);\n"
     "\t\t\t\tg.lineTo(c + size * 0.22, c - size * 0.06);\n"
     "\t\t\tcase \"editors\": // a pencil\n"
     "\t\t\t\tg.lineStyle(stroke, 0xFFFFFF, 1, false, LineScaleMode.NORMAL, CapsStyle.ROUND, JointStyle.ROUND);\n"
     "\t\t\t\tg.moveTo(c - size * 0.18, c + size * 0.18);\n"
     "\t\t\t\tg.lineTo(c + size * 0.16, c - size * 0.16);\n"
     "\t\t\t\tg.moveTo(c - size * 0.18, c + size * 0.18);\n"
     "\t\t\t\tg.lineTo(c - size * 0.2, c + size * 0.06);\n"
     "\t\t\t\tg.moveTo(c - size * 0.18, c + size * 0.18);\n"
     "\t\t\t\tg.lineTo(c - size * 0.06, c + size * 0.2);\n"
     "\t\t\tcase \"ok\":\n\t\t\t\tvar s = size * 0.2;\n")

# 8. Project: this build's package id, arm64 only, build stamp, icons, signing.
android_xml = [
    "\t<!-- Android build (android-game-ports/codename-engine) -->",
    f"\t<app package={quoteattr(package)} packageName={quoteattr(package)} if=\"android\"/>",
    "\t<architecture exclude=\"armv7\" if=\"android\"/>",
    f"\t<haxedef name=\"CNE_ANDROID_BUILD\" value={quoteattr(build_id)} if=\"android\"/>",
]
# Lime's tools run with -nocffi (no host native library), so they can copy an
# icon but not resize one. Provide every Android launcher size, made from
# upstream's own icon.png.
from PIL import Image  # noqa: E402  (installed by build-android.sh)
icon_dir = engine / "android-icons"
icon_dir.mkdir(exist_ok=True)
with Image.open(engine / "assets/images/icon.png") as icon:
    icon = icon.convert("RGBA")
    for size in (36, 48, 72, 96, 144, 192):
        icon.resize((size, size), Image.LANCZOS).save(icon_dir / f"icon-{size}.png")
        android_xml.append(f'\t<icon path="android-icons/icon-{size}.png" size="{size}" priority="1" if="android"/>')
android_xml += [
    '\t<section if="android">',
    '\t\t<config:android>',
    '\t\t\t<application android:name="io.androidgameports.crash.CrashGuardApp">',
    '\t\t\t\t<activity android:name="io.androidgameports.crash.CrashReportActivity" android:process=":crashreport"'
    ' android:exported="false" android:theme="@android:style/Theme.DeviceDefault"'
    ' android:configChanges="orientation|screenSize|screenLayout|keyboardHidden"/>',
    '\t\t\t</application>',
    '\t\t</config:android>',
    '\t</section>',
]
if keystore:
    props = dict(line.split("=", 1) for line in Path(keystore).read_text().splitlines() if "=" in line)
    android_xml.append(
        f"\t<certificate path={quoteattr(props['path'])} password={quoteattr(props['password'])} "
        f"alias={quoteattr(props['alias'])} alias-password={quoteattr(props['password'])} if=\"android\"/>")
edit("project.xml",
     "\t<!--Switch Export with Unique ApplicationID and Icon-->",
     "\n".join(android_xml) + "\n\n\t<!--Switch Export with Unique ApplicationID and Icon-->")

print(f"Prepared {engine} for Android (package {package}, build {build_id}).")
