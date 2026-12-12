#!/usr/bin/env bash
# Builds a signed arm64 Codename Engine APK from the pinned sources.
#
# Needs: ANDROID_HOME (Android SDK with cmdline-tools), JDK 17+, git, python3.
# Optional environment:
#   CNE_TOOLS     toolchain folder (default: ./.cne-tools)
#   CNE_WORK      engine checkout folder (default: ./.cne-work)
#   CNE_OUTPUT    where the APK goes (default: ./output)
#   CNE_BUILD_ID  build stamp recorded in the APK and BUILD-INFO.txt
#   CNE_KEYSTORE_B64 + CNE_KEYSTORE_PASSWORD
#                 a persistent PKCS12 signing key (alias "cne"), so new builds
#                 install over old ones and keep saves. Without it a one-off
#                 key is generated, and the previous build must be uninstalled.
set -euo pipefail
here="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=pins.env
source "$here/pins.env"
: "${ANDROID_HOME:?Set ANDROID_HOME to an Android SDK}"
export CNE_TOOLS="${CNE_TOOLS:-$PWD/.cne-tools}"
work="${CNE_WORK:-$PWD/.cne-work}"
output="${CNE_OUTPUT:-$PWD/output}"
build_id="${CNE_BUILD_ID:-${CNE_REF:0:10}-$(git -C "$here" rev-parse --short=10 HEAD 2>/dev/null || echo local)}"
mkdir -p "$work" "$output"
evidence="$output/evidence"; mkdir -p "$evidence"

step() { printf '\n==> %s\n' "$*"; }

step "Android SDK packages"
sdkmanager="$ANDROID_HOME/cmdline-tools/latest/bin/sdkmanager"
yes | "$sdkmanager" --licenses >/dev/null 2>&1 || true
"$sdkmanager" --install "ndk;$ANDROID_NDK_VERSION" "platforms;android-36" "build-tools;36.0.0" "platform-tools" >/dev/null
export ANDROID_SDK="$ANDROID_HOME" ANDROID_NDK_ROOT="$ANDROID_HOME/ndk/$ANDROID_NDK_VERSION" ANDROID_SETUP=true
if [[ -n "${JAVA_HOME_17_X64:-}" ]]; then export JAVA_HOME="$JAVA_HOME_17_X64"; fi
if [[ -n "${JAVA_HOME:-}" ]]; then export PATH="$JAVA_HOME/bin:$PATH"; fi
export HXCPP_COMPILE_THREADS="${HXCPP_COMPILE_THREADS:-$(nproc)}"

step "Haxe toolchain"
bash "$here/setup-toolchain.sh"
export PATH="$CNE_TOOLS/haxe:$CNE_TOOLS/neko:$PATH" LD_LIBRARY_PATH="$CNE_TOOLS/neko${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}" NEKOPATH="$CNE_TOOLS/neko" HAXE_STD_PATH="$CNE_TOOLS/haxe/std"
haxelib setup "$CNE_TOOLS/libs" >/dev/null
python3 "$here/patch-libs.py" "$CNE_TOOLS"

lime_dir="$CNE_TOOLS/src/lime"
# CNE_LIME_ANDROID_CACHE: optional folder that keeps ndll/Android between CI runs.
lime_cache="${CNE_LIME_ANDROID_CACHE:-}"
if [[ -n "$lime_cache" && -f "$lime_cache/liblime-64.so" && ! -f "$lime_dir/ndll/Android/liblime-64.so" ]]; then
  mkdir -p "$lime_dir/ndll/Android"
  cp -a "$lime_cache/." "$lime_dir/ndll/Android/"
  echo "Restored cached cne-lime Android libraries."
fi
# The libraries must be rebuilt whenever patch-libs.py changes what they're built from.
lime_stamp="$(sha256sum "$here/patch-libs.py" "$here/pins.env" | sha256sum | cut -c1-16)"
if [[ "$(cat "$lime_dir/ndll/Android/.cne-stamp" 2>/dev/null)" != "$lime_stamp" ]]; then
  # hxcpp doesn't notice changed defines, so drop the old objects as well.
  rm -rf "$lime_dir/ndll/Android/liblime-64.so" "$lime_dir/project/obj"
fi
if [[ ! -f "$lime_dir/ndll/Android/liblime-64.so" ]]; then
  step "Rebuild cne-lime native libraries for Android arm64 (cached afterwards)"
  haxelib run lime rebuild android -release -arm64 -nocffi -nocolor > "$evidence/lime-rebuild.txt" 2>&1 || {
    tail -60 "$evidence/lime-rebuild.txt" >&2; exit 1; }
  echo "$lime_stamp" > "$lime_dir/ndll/Android/.cne-stamp"
  if [[ -n "$lime_cache" ]]; then mkdir -p "$lime_cache" && cp -a "$lime_dir/ndll/Android/." "$lime_cache/"; fi
fi
test -f "$lime_dir/ndll/Android/liblime-64.so"

step "Codename Engine source at $CNE_REF"
engine="$work/engine"
rm -rf "$engine"
git init -q "$engine"
git -C "$engine" remote add origin "$CNE_REPO"
git -C "$engine" sparse-checkout set --cone source assets mods android
git -C "$engine" fetch -q --depth 1 --filter=blob:none origin "$CNE_REF"
git -C "$engine" checkout -q --detach FETCH_HEAD
test "$(git -C "$engine" rev-parse HEAD)" = "$CNE_REF"

step "Signing key"
key_props="$work/keystore.properties"
umask 077
if [[ -n "${CNE_KEYSTORE_B64:-}" && -n "${CNE_KEYSTORE_PASSWORD:-}" ]]; then
  printf '%s' "$CNE_KEYSTORE_B64" | base64 -d > "$work/signing.p12"
  echo "Using the persistent signing key from CNE_KEYSTORE_B64."
  key_kind=persistent
else
  rm -f "$work/signing.p12"
  CNE_KEYSTORE_PASSWORD="$(openssl rand -hex 24)"
  keytool -genkeypair -keystore "$work/signing.p12" -storetype PKCS12 -storepass "$CNE_KEYSTORE_PASSWORD" \
    -alias cne -keyalg RSA -keysize 2048 -validity 10000 -dname 'CN=Codename Engine Android test build' >/dev/null 2>&1
  echo "No persistent key configured: generated a one-off key for this build."
  key_kind=one-off
fi
printf 'path=%s\npassword=%s\nalias=cne\n' "$work/signing.p12" "$CNE_KEYSTORE_PASSWORD" > "$key_props"
umask 022

step "Prepare the engine's mobile branch"
# Pillow makes the Android launcher icon sizes from upstream's icon.png.
py="$CNE_TOOLS/py/bin/python"
if [[ ! -x "$py" ]] || ! "$py" -c 'import PIL' 2>/dev/null; then
  python3 -m venv "$CNE_TOOLS/py"
  "$py" -m pip install --quiet --disable-pip-version-check 'Pillow==11.3.0'
fi
"$py" "$here/apply-android.py" "$engine" "$CNE_ANDROID_PACKAGE" "$build_id" "$key_props"
# V-Slice note skin: arrows, receptors and holds from FNF's own assets (pinned, hash-checked).
"$py" "$here/make-vslice-notes.py" "$engine" "$CNE_TOOLS/vslice"
rm -rf "$engine/.git"

step "Build APK (Haxe -> C++ -> arm64, then Gradle)"
cd "$engine"
haxelib run lime build android -release -arm64 -nocffi -nocolor 2>&1 | tee "$evidence/lime-build.txt" | grep -vE '^\s*$|Compiling |^ - ' || true
find_apk() { find export/release/android/bin/app/build/outputs/apk/release -name '*.apk' -print -quit 2>/dev/null || true; }
# Gradle downloads its plugins from Maven, which sometimes answers 429 (rate
# limited). The native libraries are already built, so retry only Gradle.
for wait_s in 60 120 240; do
  [[ -n "$(find_apk)" ]] && break
  [[ -f export/release/android/bin/app/src/main/jniLibs/arm64-v8a/libApplicationMain.so ]] || break
  echo "Gradle did not produce an APK; retrying in ${wait_s}s."
  sleep "$wait_s"
  (cd export/release/android/bin && ./gradlew assembleRelease --no-daemon) >>"$evidence/lime-build.txt" 2>&1 || true
done
rm -f "$key_props" "$work/signing.p12"
apk="$(find_apk)"
if [[ -z "$apk" ]]; then
  echo "No APK was produced. Last build lines:" >&2
  tail -60 "$evidence/lime-build.txt" >&2
  exit 1
fi

step "Verify the APK"
bt="$ANDROID_HOME/build-tools/36.0.0"
"$bt/apksigner" verify --verbose --print-certs "$apk" | grep -vE 'WARNING' | tee "$evidence/signature.txt"
"$bt/aapt2" dump badging "$apk" > "$evidence/badging.txt"
grep -F "package: name='$CNE_ANDROID_PACKAGE'" "$evidence/badging.txt"
grep -F "native-code: 'arm64-v8a'" "$evidence/badging.txt"
python3 - "$apk" "$evidence/apk-contents.txt" <<'PY'
import sys, zipfile, collections
apk, report = sys.argv[1:]
with zipfile.ZipFile(apk) as z:
    names = z.namelist()
    libs = sorted(n for n in names if n.startswith("lib/"))
    assets = [n for n in names if n.startswith("assets/assets/")]
    required = ["lib/arm64-v8a/libApplicationMain.so", "lib/arm64-v8a/liblime.so",
                "assets/assets/data/config/freeplaySonglist.txt",
                "assets/assets/images/game/notes/default.xml"]
    missing = [r for r in required if r not in names]
    by_dir = collections.Counter(n.split("/")[2] for n in assets if n.count("/") > 2)
    lines = [f"native: {l} ({z.getinfo(l).file_size} bytes)" for l in libs]
    lines += [f"packaged engine assets: {len(assets)} files"]
    lines += [f"  {d}: {c}" for d, c in sorted(by_dir.items())]
    open(report, "w").write("\n".join(lines) + "\n")
    print("\n".join(lines))
    if missing:
        sys.exit(f"Missing from APK: {missing}")
PY
name="Codename-Engine-Android-arm64.apk"
cp "$apk" "$output/$name"
(cd "$output" && sha256sum "$name" | tee SHA256.txt)
printf 'engine=%s\nbuild_id=%s\npackage=%s\nsigning=%s\n' "$CNE_REF" "$build_id" "$CNE_ANDROID_PACKAGE" "$key_kind" > "$output/BUILD-INFO.txt"
echo "Built $output/$name"
