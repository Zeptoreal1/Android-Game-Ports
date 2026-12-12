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

# 7. Project: this build's package id, arm64 only, build stamp, icons, signing.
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
