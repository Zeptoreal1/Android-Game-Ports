#!/usr/bin/env bash
set -euo pipefail
[[ "${GITHUB_REPOSITORY:-}" == Zeptoreal1/Android-Game-Ports && "${GITHUB_REF:-}" == refs/heads/impostor-v4-level-test ]]
root="$PWD"
APK="$root/output/VS-Impostor-V4-Clean-Android-arm64.apk"
PKG=io.vsimpostor.v4.clean20
export APK PKG
(cd "$root/output"; sha256sum -c SHA256.txt)
"$ANDROID_HOME/build-tools/36.0.0/apksigner" verify "$APK"
sha="$(sha256sum "$APK" | cut -d ' ' -f1)"
export APK_SHA="$sha"
# Only reclaim known compiler outputs on this disposable runner after signing and audit.
test -s "$root/evidence/original-assets.json"
test -s "$root/evidence/signature.txt"
[[ "$root" == "$(realpath -e "${GITHUB_WORKSPACE:?}")" ]]
runner_tmp="$(realpath -e "${RUNNER_TEMP:?}")"
df -hP "$root" "$runner_tmp" "$ANDROID_HOME"
for scratch in "$runner_tmp/v4-tools" "$runner_tmp/v4-package" "$root/engine/export/release/android"; do
  [[ ! -e "$scratch" && ! -L "$scratch" ]] && continue
  [[ -d "$scratch" && ! -L "$scratch" && "$(realpath -e "$scratch")" == "$scratch" ]]
  if [[ "$scratch" == "$root/"* ]]; then
    tracked="$(git ls-files -- engine/export/release/android)"
    [[ -z "$tracked" ]]
  fi
  if mountpoint -q -- "$scratch"; then
    echo "Refusing to remove a mounted build directory: $scratch" >&2
    exit 1
  fi
  du -sh -- "$scratch"
  rm -rf --one-file-system -- "$scratch"
done
(cd "$root/output"; sha256sum -c SHA256.txt)
df -hP "$root" "$runner_tmp" "$ANDROID_HOME"
df -iP "$root" "$runner_tmp" "$ANDROID_HOME"
# Headroom for unpacking the image and running the sparse AVD.
for mount_path in "$ANDROID_HOME" "$runner_tmp"; do
  free_kib="$(df -Pk -- "$mount_path" | awk 'NR == 2 {print $4}')"
  if [[ ! "$free_kib" =~ ^[0-9]+$ ]] || (( free_kib < 7*1024*1024 )); then
    echo "Insufficient disk space for original V4 emulator: $mount_path (${free_kib:-unknown} KiB available)" >&2
    exit 1
  fi
done
sdk_tool="$(find "$ANDROID_HOME/cmdline-tools" -type f -path '*/bin/sdkmanager' | sort -V | tail -1)"
test -x "$sdk_tool"
export PATH="$ANDROID_HOME/emulator:$ANDROID_HOME/platform-tools:$PATH"
"$sdk_tool" 'emulator' 'platform-tools' 'system-images;android-30;google_apis;x86_64'
test -c /dev/kvm
# Same CI-only emulator setup as the already authorized project QA.
if [[ ! -r /dev/kvm || ! -w /dev/kvm ]]; then sudo setfacl -m "u:$(id -un):rw" /dev/kvm; fi
emulator -accel-check
df -h .
mkdir -p "$root/qa/boot"
cd "$root/qa/boot"
mkdir -p qa
export ANDROID_AVD_HOME="$RUNNER_TEMP/v4-avds"
mkdir -p "$ANDROID_AVD_HOME/v4qa.avd"
printf 'path=%s\ntarget=android-30\navd.ini.encoding=UTF-8\n' "$ANDROID_AVD_HOME/v4qa.avd" > "$ANDROID_AVD_HOME/v4qa.ini"
cat > "$ANDROID_AVD_HOME/v4qa.avd/config.ini" <<AVD
AvdId=v4qa
target=android-30
abi.type=x86_64
hw.cpu.arch=x86_64
image.sysdir.1=$ANDROID_HOME/system-images/android-30/google_apis/x86_64/
tag.id=google_apis
tag.display=Google APIs
hw.ramSize=2048
hw.cpu.ncore=2
hw.lcd.width=960
hw.lcd.height=540
hw.lcd.density=160
hw.initialOrientation=landscape
hw.keyboard=yes
hw.gpu.enabled=yes
disk.dataPartition.size=8G
fastboot.forceColdBoot=yes
AVD
truncate -s 8G "$RUNNER_TEMP/v4-data.img"
"$ANDROID_HOME/emulator/bin64/mkfs.ext4" -q -F -m 0 -L data "$RUNNER_TEMP/v4-data.img"
emulator -avd v4qa -accel on -no-window -no-audio -no-snapshot -gpu swiftshader_indirect -data "$RUNNER_TEMP/v4-data.img" -no-boot-anim >qa/emulator.txt 2>&1 &
timeout 100 adb wait-for-device
for t in $(seq 1 48); do
  if [[ "$(adb shell getprop sys.boot_completed | tr -d '\r')" == 1 ]]; then break; fi
  sleep 5
done
test "$(adb shell getprop sys.boot_completed | tr -d '\r')" = 1
adb shell svc wifi disable || true
adb shell svc data disable || true
adb shell input keyevent 82

adb install --streaming "$APK"
echo "Exact APK for all cases: $sha"
adb shell getprop ro.product.cpu.abilist
summary="${GITHUB_STEP_SUMMARY:-$root/qa/ci-summary.md}"
printf '### Same-runner Android QA\n\nAPK SHA-256: `%s`\n\n' "$sha" >> "$summary"
fail=0
for song in o2 boiling-point danger; do
  sw="$root/qa/$song"; mkdir -p "$sw"
  if (cd "$sw"; timeout 8m bash "$root/scripts/v4-clean20-emulator-song.sh" "$song"); then
    echo "PASS $song: target startup, live foreground, and touch delivered to lane handler (not a hit judgment or physical phone)." | tee -a "$summary"
  else
    echo "FAIL $song: inspect this case’s logs and evidence if artifact upload is available." | tee -a "$summary"
    for log in "$sw/qa/level.txt" "$sw/qa/final-gameplay.txt"; do
      if [[ -f "$log" ]]; then
        grep -Ei 'v4-qa|v4-level|OriginalApkAssets|V4 Android chart|Fatal signal|Error compiling fragment shader|no matching overloaded function|Missing original Android' "$log" | tail -45 || true
      fi
    done
    fail=1
  fi
done
adb emu kill || true
exit "$fail"
