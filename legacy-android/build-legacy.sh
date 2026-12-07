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
python3 - "$a/AndroidManifest.xml" "$w/AndroidManifest.xml" <<'PY'
import sys, xml.etree.ElementTree as E
ns='http://schemas.android.com/apk/res/android'
E.register_namespace('android', ns)
doc=E.parse(sys.argv[1]); root=doc.getroot()
assert root.get('package') == 'io.vsimpostor.legacy.android'
root.set('{'+ns+'}versionCode','10105')
root.set('{'+ns+'}versionName','1.1.3-android-qa3')
root.find('application').set('{'+ns+'}extractNativeLibs','true')
doc.write(sys.argv[2],encoding='utf-8',xml_declaration=True)
PY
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
(cd "$root/legacy-output"; sha256sum *.apk | tee SHA256.txt)
python3 "$root/legacy-android/qa/audit-apk-assets.py" "$out" | tee "$root/legacy-evidence/startup-assets.txt"
