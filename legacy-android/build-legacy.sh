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
export ANDROID_NDK_ROOT="$ANDROID_HOME/ndk/27.2.12479018" ANDROID_SDK="$ANDROID_HOME" ANDROID_SETUP=true
export HXCPP_COMPILE_THREADS=4 HXCPP_EXIT_ON_ERROR=1
sdkmanager 'ndk;27.2.12479018' 'build-tools;36.0.0' 'platforms;android-35'
cd "$source"
haxelib setup "$build/tools"
haxelib install hxpkg --quiet
haxelib run hxpkg install 2>&1 | tee "$root/legacy-evidence/libraries.txt"
haxelib install hxp 1.3.0 --quiet
haxelib install format 3.8.0 --quiet
haxelib install tink_core 1.26.0 --quiet
# The pinned FunkinCrew Lime fork uses symbols that are absent from stock Lime's native binaries.
limedir="$(haxelib libpath lime | head -1)"
hxdir="$(haxelib libpath hxcpp | head -1)"
test -d "$limedir"; test -d "$hxdir"
git -C "$limedir" submodule update --init --recursive --jobs 4
(cd "$hxdir/tools/hxcpp"; haxe compile.hxml)
if [[ ! -s "$limedir/ndll/Android/liblime-64.so" ]]; then
 (cd "$limedir"; haxelib run lime rebuild android -eval -nocffi -nocolor -release -arm64 -D HXCPP_ARM64)
fi
haxelib run lime build Project.xml android -eval -nocffi -release -arm64 -D HXCPP_ARM64 2>&1 | tee "$root/legacy-evidence/build.txt"
apk="$(find export/release/android -type f -iname '*.apk' | head -1)"
test -n "$apk"; test -s "$apk"
python3 - "$apk" <<'PY'
from zipfile import ZipFile
from sys import argv
with ZipFile(argv[1]) as z:
    infos=z.infolist()
    assert any(i.filename.startswith('lib/arm64-v8a/') and i.file_size>0 for i in infos)
    songs=[i for i in infos if 'songs/' in i.filename and i.filename.lower().endswith('.ogg')]
    videos=[i for i in infos if i.filename.lower().endswith('.mp4')]
    assert len(songs)>=50 and all(i.file_size>0 for i in songs),len(songs)
    assert len(videos)>=20 and all(i.file_size>0 for i in videos),len(videos)
    assert z.testzip() is None
    print(len(songs),'nonempty Ogg stems;',len(videos),'nonempty original videos; ZIP CRC passed.')
PY
tools="$ANDROID_HOME/build-tools/36.0.0"
mkdir -p "$root/legacy-output"
out="$root/legacy-output/VS-Impostor-Legacy-Android-arm64.apk"
if "$tools/apksigner" verify "$apk" >/dev/null 2>&1; then
 cp "$apk" "$out"
else
 keytool -genkeypair -noprompt -keystore "$build/local-test.jks" -alias legacybuild -storepass android -keypass android -dname 'CN=Legacy Android Test' -keyalg RSA -keysize 2048 -validity 3650
 "$tools/zipalign" -P 16 -f 4 "$apk" "$build/aligned.apk"
 "$tools/apksigner" sign --ks "$build/local-test.jks" --ks-pass pass:android --key-pass pass:android --out "$out" "$build/aligned.apk"
fi
"$tools/apksigner" verify --verbose "$out" | tee "$root/legacy-evidence/signature.txt"
"$tools/aapt" dump badging "$out" | tee "$root/legacy-evidence/badging.txt"
(cd "$root/legacy-output"; sha256sum *.apk > SHA256.txt)
