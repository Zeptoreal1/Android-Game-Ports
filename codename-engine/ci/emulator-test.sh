#!/usr/bin/env bash
# Boot smoke test on a running emulator: installs the APK, launches it, and
# checks that it stays alive in the foreground through the title screen and a
# few touches. Saves screenshots and logs. Assumes a landscape screen.
#
# This proves the app boots and survives touch input. It does not prove a
# song is playable; that needs a person (or a longer scripted run) to judge.
#
# Usage: emulator-test.sh <apk> <package> <evidence dir>
set -euo pipefail
apk="$1" pkg="$2" qa="$3"
mkdir -p "$qa"

note() { printf '[%s] %s\n' "$(date +%T)" "$*"; }
shot() { adb exec-out screencap -p >"$qa/$1.png"; note "screenshot $1.png"; }
# A short hold, like a real finger (adb's plain tap is near-instant).
tap() { adb shell input swipe "$1" "$2" "$1" "$2" "${3:-120}"; }
alive() { adb shell pidof "$pkg" >/dev/null 2>&1; }
foreground() {
  adb shell dumpsys activity activities | grep -E 'mResumedActivity|topResumedActivity' | grep -F "$pkg" >/dev/null
}
check() {
  if ! alive; then note "FAIL: the game process exited ($1)"; exit 1; fi
  if ! foreground; then note "FAIL: the game is not in the foreground ($1)"; exit 1; fi
  note "ok: alive and in the foreground ($1)"
}

finish() {
  set +e
  adb logcat -d >"$qa/logcat-full.txt"
  adb logcat -d -b crash >"$qa/logcat-crash.txt"
  adb shell dumpsys activity exit-info "$pkg" >"$qa/exit-info.txt" 2>&1
  echo "--- crash buffer ---"; tail -60 "$qa/logcat-crash.txt"
}
trap finish EXIT

read -r w h < <(adb shell wm size | awk -F'[ x]' '/size/{print $(NF-1), $NF}')
(( w > h )) || { t=$w; w=$h; h=$t; }   # the game runs in landscape
note "screen ${w}x${h}"

adb install --streaming "$apk"
adb logcat -c
adb shell monkey -p "$pkg" -c android.intent.category.LAUNCHER 1 >/dev/null
note "launched $pkg"

for s in 5 15 30; do sleep "$s"; check "after boot +${s}s"; done
shot 01-title

# Tap through the title and intro into the menus.
for i in 1 2 3; do tap $((w / 2)) $((h / 2)); sleep 6; check "title tap $i"; done
shot 02-after-title-taps

# Touch each quarter of the screen, as the gameplay hitboxes would be touched.
for q in 1 3 5 7; do tap $((w * q / 8)) $((h / 2)) 90; sleep 1; done
sleep 4
check "quarter taps"
shot 03-after-quarter-taps

# Android Back must not close the game.
adb shell input keyevent 4
sleep 4
check "Back"
shot 04-after-back

note "PASS: boot, title, touch input and Back with the app alive in the foreground."
