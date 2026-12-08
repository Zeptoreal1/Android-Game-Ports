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
mkdir -p "$build"/{hxcpp-pinned,hxpkg-deps}
python3 - "$source/.hxpkg" "$build/hxpkg-deps/.hxpkg" "$hxcpp_pin" <<'PY'
import json,sys
from pathlib import Path
src,dst,pin=sys.argv[1:]
profiles=json.loads(Path(src).read_text())
matches=[p for group in profiles for p in group['pkgs'] if p['name']=='hxcpp']
assert len(matches)==1 and matches[0].get('branch')==pin and matches[0].get('link')=='https://github.com/FunkinCrew/hxcpp',matches
for group in profiles:
    group['pkgs']=[p for p in group['pkgs'] if p['name']!='hxcpp']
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
haxelib install hxpkg --quiet
# Use the same per-run library repository from both sibling directories.
(cd "$build/hxpkg-deps"; haxelib run hxpkg install --global) 2>&1 | tee "$root/legacy-evidence/libraries.txt"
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
git -C "$limedir" submodule update --init --recursive --jobs 4
test -s "$hxdir/hxcpp.n"
if [[ ! -s "$limedir/ndll/Android/liblime-64.so" ]]; then
 (cd "$limedir"; haxelib run lime rebuild android -eval -nocffi -nocolor -release -arm64 -D HXCPP_ARM64)
fi
# Generate Android source only. Package it directly with Android SDK tools, without Gradle.
haxelib run lime update Project.xml android -eval -nocffi -release -arm64 -D HXCPP_ARM64 2>&1 | tee "$root/legacy-evidence/lime-update.txt"
target=export/release/android
a="$target/bin/app/src/main"
w="$build/apk-package"
tools="$ANDROID_HOME/build-tools/36.0.0"
platform="$ANDROID_HOME/platforms/android-35/android.jar"
mkdir -p "$w"/{java,classes,dex} "$root/legacy-output"
python3 - "$a/AndroidManifest.xml" "$a/java" "$w/AndroidManifest.xml" <<'PY'
import re, sys, xml.etree.ElementTree as E
from pathlib import Path
src, java, dst = map(Path, sys.argv[1:])
expected = 'io.vsimpostor.legacy.android'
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
root.set(attr('versionCode'), '10105')
root.set(attr('versionName'), '1.1.3-android-qa3')
app.set(attr('extractNativeLibs'), 'true')
doc.write(dst,encoding='utf-8',xml_declaration=True)
PY
test -f "$target/haxe/release.hxml"
haxe "$target/haxe/release.hxml" -D android -D PLATFORM=android-28 -D HXCPP_ARM64 2>&1 | tee "$root/legacy-evidence/haxe.txt"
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
out="$root/legacy-output/VS-Impostor-Legacy-Android-arm64.apk"
umask 077
export pass="$(openssl rand -hex 24)"
key="$w/private-qa.p12"
keytool -genkeypair -keystore "$key" -storetype PKCS12 -storepass:env pass -alias legacyqa -keyalg RSA -keysize 2048 -validity 7 -dname 'CN=Legacy Android Private QA'
"$tools/apksigner" sign --ks "$key" --ks-pass env:pass --ks-key-alias legacyqa --v4-signing-enabled false --alignment-preserved true --out "$out" "$w/aligned.apk"
rm "$key" "$w/aligned.apk"; unset pass
"$tools/apksigner" verify --verbose "$out" | tee "$root/legacy-evidence/signature.txt"
"$tools/zipalign" -c -P 16 4 "$out"
"$tools/aapt2" dump badging "$out" | tee "$root/legacy-evidence/badging.txt"
grep -F "package: name='io.vsimpostor.legacy.android'" "$root/legacy-evidence/badging.txt" >/dev/null || { echo '::error::Unexpected signed APK package'; exit 1; }
grep -F "launchable-activity: name='io.vsimpostor.legacy.android.MainActivity'" "$root/legacy-evidence/badging.txt" >/dev/null || { echo '::error::Unexpected signed APK launch activity'; exit 1; }
(cd "$root/legacy-output"; sha256sum *.apk | tee SHA256.txt)
python3 "$root/legacy-android/qa/audit-apk-assets.py" "$out" | tee "$root/legacy-evidence/startup-assets.txt"
