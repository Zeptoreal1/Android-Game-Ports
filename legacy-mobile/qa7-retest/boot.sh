#!/usr/bin/env bash
set -euo pipefail
test "$GITHUB_ACTIONS" = true
test "$GITHUB_REPOSITORY" = Zeptoreal1/Android-Game-Ports
test "$GITHUB_REF" = refs/heads/impostor-legacy-android
export ANDROID_SERIAL=emulator-5562
export PATH="$ANDROID_HOME/emulator:$ANDROID_HOME/platform-tools:$PATH"
mkdir -p qa7-evidence
test "$(cat qa7-evidence/apk.sha256)" = 6df60f2b221d9bc6bbec9f5b10870a84b4267bed0a6aeddb63c56c7cb127fae9
printf '%s  %s\n' "$(cat qa7-evidence/apk.sha256)" "$APK" | sha256sum -c -
cleanup() {
  if [[ -n "${emulator_pid:-}" ]]; then
    timeout 12 adb -s "$ANDROID_SERIAL" emu kill >/dev/null 2>&1 || true
  fi
}
trap cleanup EXIT
test -e /dev/kvm
sudo setfacl -m "u:$(id -un):rw" /dev/kvm
sdk_tool="$(find "$ANDROID_HOME/cmdline-tools" -type f -path '*/bin/sdkmanager' | sort -V | tail -1)"
test -x "$sdk_tool"
# Keep SDK unpacking and the sparse AVD staging budgets separate unless they share a mount.
storage_preflight() {
  local phase="$1"
  df -hP "$GITHUB_WORKSPACE" "$RUNNER_TEMP" "$ANDROID_HOME"
  df -iP "$GITHUB_WORKSPACE" "$RUNNER_TEMP" "$ANDROID_HOME"
  python3 - "$phase" <<'PY'
import os, sys
from pathlib import Path

sdk = Path(os.environ['ANDROID_HOME'])
temp = Path(os.environ['RUNNER_TEMP'])
def check(path, gib):
    stats = os.statvfs(path)
    available = stats.f_bavail * stats.f_frsize
    if available < gib * 1024**3 or (stats.f_files and stats.f_favail < 10000):
        raise SystemExit(f'::error::Legacy host storage ({sys.argv[1]}): {path} '
                         f'has {available / 1024**3:.1f} GiB free and {stats.f_favail} free inodes; '
                         f'need at least {gib} GiB and 10000 inodes where reported')

if sys.argv[1] == 'before-sdk':
    image = sdk / 'system-images/android-30/google_apis/x86_64/system.img'
    sdk_budget = 1 if image.is_file() and image.stat().st_size > 0 else 6
    if os.stat(sdk).st_dev == os.stat(temp).st_dev:
        check(sdk, sdk_budget + 3)
    else:
        check(sdk, sdk_budget)
        check(temp, 3)
else:
    check(temp, 3)
PY
}
storage_preflight before-sdk
"$sdk_tool" 'emulator' 'platform-tools' 'system-images;android-30;google_apis;x86_64'
storage_preflight before-avd
export ANDROID_SDK_ROOT="$ANDROID_HOME"
export ANDROID_AVD_HOME="$RUNNER_TEMP/port-avds"
mkdir -p "$ANDROID_AVD_HOME/port-qa.avd"
printf 'path=%s\ntarget=android-30\navd.ini.encoding=UTF-8\n' "$ANDROID_AVD_HOME/port-qa.avd" > "$ANDROID_AVD_HOME/port-qa.ini"
cat > "$ANDROID_AVD_HOME/port-qa.avd/config.ini" <<AVD
AvdId=port-qa
target=android-30
abi.type=x86_64
hw.cpu.arch=x86_64
image.sysdir.1=$ANDROID_HOME/system-images/android-30/google_apis/x86_64/
tag.id=google_apis
tag.display=Google APIs
hw.ramSize=2048
hw.cpu.ncore=2
hw.lcd.width=1600
hw.lcd.height=720
hw.lcd.density=160
hw.initialOrientation=landscape
hw.keyboard=yes
hw.gpu.enabled=yes
disk.dataPartition.size=8G
fastboot.forceColdBoot=yes
AVD
emulator -list-avds | grep -Fx port-qa
truncate -s 8G "$RUNNER_TEMP/port-qa-data.img"
"$ANDROID_HOME/emulator/bin64/mkfs.ext4" -q -F -m 0 -L data "$RUNNER_TEMP/port-qa-data.img"
emulator -avd port-qa -port 5562 -accel on -no-window -no-audio -no-snapshot -gpu swiftshader_indirect -data "$RUNNER_TEMP/port-qa-data.img" -no-boot-anim >qa7-evidence/emulator.txt 2>&1 &
emulator_pid=$!
for attempt in $(seq 1 30); do
  kill -0 "$emulator_pid" || { echo 'Emulator process stopped before ADB became ready'; exit 1; }
  if timeout 3 adb shell getprop ro.build.version.sdk 2>/dev/null | grep -Fx 30; then break; fi
  sleep 3
done
timeout 15 adb wait-for-device
for attempt in $(seq 1 48); do
  if [[ "$(adb shell getprop sys.boot_completed | tr -d '\r')" == 1 ]]; then break; fi
  sleep 5
done
[[ "$(adb shell getprop sys.boot_completed | tr -d '\r')" == 1 ]]
adb shell getprop ro.product.cpu.abilist | tee qa7-evidence/abis.txt
grep -Eq '(^|,)arm64-v8a(,|[[:space:]]|$)' qa7-evidence/abis.txt || { echo "Emulator does not advertise ARM64"; exit 1; }
adb shell svc wifi disable || true
adb shell svc data disable || true
adb shell df -h /data
adb shell settings put global window_animation_scale 0
adb shell settings put global transition_animation_scale 0
adb shell input keyevent 82
adb logcat -c
[[ "$(adb -s "$ANDROID_SERIAL" shell getprop ro.kernel.qemu | tr -d '\r')" == 1 ]]
adb -s "$ANDROID_SERIAL" shell getprop ro.build.fingerprint > qa7-evidence/system-fingerprint.txt
emulator -version > qa7-evidence/emulator-version.txt
adb -s "$ANDROID_SERIAL" install --streaming "$APK"
pkg=io.vsimpostor.legacy.qa.unlocked
mapfile -t pkgfiles < <(adb -s "$ANDROID_SERIAL" shell pm path "$pkg" | tr -d '\r' | sed -n 's/^package://p')
[[ "${#pkgfiles[@]}" == 1 && "${pkgfiles[0]}" == /data/app/*/base.apk ]]
installed="$(adb -s "$ANDROID_SERIAL" shell sha256sum "${pkgfiles[0]}" | tr -d '\r' | cut -d' ' -f1)"
[[ "$installed" == "$(cat qa7-evidence/apk.sha256)" ]]
printf 'Installed base APK SHA-256: %s\n' "$installed" | tee qa7-evidence/installed-base.txt
export QA7_EVIDENCE="$PWD/qa7-evidence"
timeout 26m /usr/bin/python3 -B legacy-mobile/qa7-retest/driver.py
