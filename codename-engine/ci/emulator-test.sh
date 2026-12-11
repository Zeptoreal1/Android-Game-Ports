#!/usr/bin/env bash
# Plays the APK on a running emulator using only touch input, and saves real
# screenshots and logs along the way. Assumes a 960x540 landscape screen.
#
# Usage: emulator-test.sh <apk> <package> <evidence dir>
set -euo pipefail
apk="$1" pkg="$2" qa="$3"
mkdir -p "$qa"

# TouchControls layout on 960x540: button = 0.15 * 540 = 81 px.
# D-pad centre (1.6b, h-1.6b) = (130, 410); A = (w-1.2b, h-1.2b); B = (w-2.5b, h-0.9b).
PAD_UP=(130 329); PAD_DOWN=(130 491); PAD_A=(863 443); PAD_B=(758 467)
LANES_X=(120 360 600 840); LANE_Y=300

note() { printf '[%s] %s\n' "$(date +%T)" "$*"; }
shot() { adb exec-out screencap -p >"$qa/$1.png"; note "screenshot $1.png"; }
# A short hold, like a real finger (adb's plain tap is near-instant).
tap() { adb shell input swipe "$1" "$2" "$1" "$2" "${3:-120}"; }
engine_log() { adb logcat -d -s CodenameEngine:I 2>/dev/null; }
alive() { adb shell pidof "$pkg" >/dev/null 2>&1; }

wait_for() {
  local marker="$1" seconds="$2" waited=0
  while (( waited < seconds )); do
    if engine_log | grep -F -- "$marker" >/dev/null; then note "seen: $marker"; return 0; fi
    if ! alive; then note "FAIL: the game process exited while waiting for: $marker"; return 1; fi
    sleep 2; waited=$((waited + 2))
  done
  note "FAIL: no '$marker' within ${seconds}s"
  return 1
}

foreground() {
  adb shell dumpsys activity activities | grep -E 'mResumedActivity|topResumedActivity' | grep -F "$pkg" >/dev/null
}

finish() {
  set +e
  engine_log >"$qa/codename-engine-log.txt"
  adb logcat -d >"$qa/logcat-full.txt"
  adb logcat -d -b crash >"$qa/logcat-crash.txt"
  adb shell dumpsys activity exit-info "$pkg" >"$qa/exit-info.txt" 2>&1
  echo "--- engine log (last 60 lines) ---"; tail -60 "$qa/codename-engine-log.txt"
  echo "--- crash buffer ---"; tail -40 "$qa/logcat-crash.txt"
}
trap finish EXIT

adb install --streaming "$apk"
adb logcat -c
adb shell monkey -p "$pkg" -c android.intent.category.LAUNCHER 1 >/dev/null
note "launched $pkg"

# 1. First launch: the packaged files are copied to app storage behind a progress bar.
sleep 8
shot 01-first-launch-preparing-files
wait_for '[cne-android] extracted' 900
engine_log | grep -F '[cne-android] extracted'
engine_log | grep -F '[cne-android] storage'

# 2. Title screen.
wait_for '[cne-android] state funkin.menus.TitleState' 240
sleep 10
shot 02-title
for attempt in 1 2 3; do
  tap 480 200
  sleep 8
  engine_log | grep -qF '[cne-android] state funkin.menus.MainMenuState' && break
done
wait_for '[cne-android] state funkin.menus.MainMenuState' 30
sleep 4
shot 03-main-menu-with-touch-pad

# 3. Main menu -> Freeplay using the on-screen D-pad and A button.
tap "${PAD_DOWN[@]}"
sleep 2
shot 04-main-menu-freeplay-selected
tap "${PAD_A[@]}"
wait_for '[cne-android] state funkin.menus.FreeplayState' 60
sleep 6
shot 05-freeplay

# 4. Start the selected song with A, and wait for gameplay mode.
tap "${PAD_A[@]}"
wait_for '[cne-android] state funkin.game.PlayState' 180
wait_for '[cne-android] touch mode gameplay' 180
sleep 8
shot 06-gameplay

# 5. Tap each lane; the log proves the taps reached the player's strumline.
for x in "${LANES_X[@]}"; do tap "$x" "$LANE_Y" 90; sleep 0.5; done
for lane in 0 1 2 3; do wait_for "[cne-android] strumline input from touch lane $lane/4" 20; done
adb shell input swipe 600 "$LANE_Y" 600 "$LANE_Y" 2500 &
sleep 1
shot 07-gameplay-holding-lane-3
wait
sleep 6
shot 08-gameplay-later

# 6. Android Back pauses the song instead of leaving the app.
adb shell input keyevent 4
wait_for '[cne-android] system back in gameplay' 15
wait_for '[cne-android] touch mode menu' 15
sleep 3
shot 09-paused-by-back-button
if ! foreground; then note "FAIL: Back left the game"; exit 1; fi
alive

note "PASS: launch, file preparation, title, menus via touch pad, song start, lane input and Back-to-pause."
