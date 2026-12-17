#!/usr/bin/env bash
# Builds Chat Fusion with only the Android SDK (aapt2, javac, d8, zipalign, apksigner).
# The app has no third-party dependencies, so no Gradle or Maven download is needed.
# Usage: ANDROID_HOME=/path/to/sdk ./build-apk.sh   -> build/chat-fusion.apk
set -euo pipefail
cd "$(dirname "$0")"
SDK="${ANDROID_HOME:?set ANDROID_HOME}"
BT="$SDK/build-tools/${BUILD_TOOLS:-35.0.0}"
JAR="$SDK/platforms/android-${PLATFORM:-35}/android.jar"
OUT=build; rm -rf "$OUT"; mkdir -p "$OUT/res" "$OUT/classes" "$OUT/dex"
M=app/src/main
"$BT/aapt2" compile --dir "$M/res" -o "$OUT/res/res.zip"
"$BT/aapt2" link -o "$OUT/base.apk" -I "$JAR" --manifest "$M/AndroidManifest.xml" \
  --min-sdk-version 26 --target-sdk-version 35 --version-code 35 --version-name 3.5.0 \
  --rename-manifest-package io.chatfusion.mobile -A "$M/assets" --java "$OUT/gen" "$OUT/res/res.zip"
javac -source 17 -target 17 -encoding UTF-8 -nowarn -cp "$JAR" -d "$OUT/classes" \
  $(find "$M/java" "$OUT/gen" -name '*.java')
"$BT/d8" --release --min-api 26 --lib "$JAR" --output "$OUT/dex" $(find "$OUT/classes" -name '*.class')
cp "$OUT/base.apk" "$OUT/unsigned.apk"
(cd "$OUT/dex" && zip -q -j ../unsigned.apk classes.dex)
"$BT/zipalign" -f -p 4 "$OUT/unsigned.apk" "$OUT/aligned.apk"
KS="${KEYSTORE:-$OUT/debug.keystore}"
if [ ! -f "$KS" ]; then
  keytool -genkeypair -keystore "$KS" -storepass android -keypass android -alias fusion \
    -dname "CN=Chat Fusion test build" -keyalg RSA -keysize 2048 -validity 3650 >/dev/null 2>&1
fi
"$BT/apksigner" sign --ks "$KS" --ks-pass pass:"${KS_PASS:-android}" --ks-key-alias "${KS_ALIAS:-fusion}" \
  --out "$OUT/chat-fusion.apk" "$OUT/aligned.apk"
"$BT/apksigner" verify "$OUT/chat-fusion.apk"
sha256sum "$OUT/chat-fusion.apk"
