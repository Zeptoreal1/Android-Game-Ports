#!/usr/bin/env bash
set -euo pipefail
SONG="${1:?song required}"
case "$SONG" in o2|boiling-point|danger) ;; *) exit 2;; esac
mkdir -p qa
collect() {
  status=$?
  set +e
  timeout 10 adb logcat -b crash -d >qa/crash.txt
  timeout 10 adb logcat -b all -d >qa/logcat.txt
  timeout 10 adb shell dumpsys activity exit-info "$PKG" >qa/exits.txt
  grep -E '\[v4-qa\]|\[v4-level\]|V4 Android chart:|SIGSEGV|E Exception:' qa/logcat.txt | tail -35
  if (( status != 0 )); then timeout 8 adb exec-out screencap -p >qa/99-failure.png; fi
}
trap collect EXIT
adb shell am force-stop "$PKG"
adb shell pm clear "$PKG" | grep -F Success
adb logcat -c
adb shell am start -W -n "$PKG/.MainActivity"
sleep 12
adb exec-out screencap -p >qa/01-startup.png
adb shell input touchscreen swipe 480 271 480 271 420
sleep 4
adb exec-out screencap -p >qa/02-after-opening-tap.png
wait_for_game() {
  local marker="$1" output="$2" attempts="$3"
  for ((attempt=0; attempt<attempts; attempt++)); do
    adb logcat -b all -d >"$output"
    if grep -F "$marker" "$output" | tail -n 1; then return 0; fi
    if grep -E 'E Exception:.*(lime.utils.Assets|Missing original Android|Could not decode)' "$output" | tail -n 1; then
      echo "Game hit a fatal asset error before: $marker" >&2
      return 1
    fi
    if ! adb shell pidof "$PKG"; then
      echo "Game process exited before: $marker" >&2
      return 1
    fi
    if [[ "$marker" == '[v4-qa] song started:' ]] && grep -Fq '[v4-level] original dialogue ready' "$output" && ! grep -Fq '[v4-level] original dialogue finished' "$output"; then
      if [[ ! -s qa/06b-story-dialogue.png ]]; then adb exec-out screencap -p >qa/06b-story-dialogue.png; fi
      adb shell input touchscreen swipe 500 415 500 415 190
      sleep 1
    else
      sleep 4
    fi
  done
  echo "Game did not log: $marker" >&2
  return 1
}
tap() { adb shell input touchscreen swipe "$1" "$2" "$1" "$2" 320; }
wait_for_game '[v4-qa] title controls constructed' qa/startup.txt 20 || {
  adb exec-out screencap -p >qa/03-after-video.png; exit 1;
}
sleep 10
adb exec-out screencap -p >qa/03-title-screen.png
# The title accepts taps anywhere; avoid tapping over real menu buttons.
tap 480 80
sleep 14
adb logcat -b all -d >qa/menu-precheck.txt
if ! grep -Fq '[v4-qa] main menu constructed' qa/menu-precheck.txt; then tap 480 80; fi
wait_for_game '[v4-qa] main menu constructed' qa/menu.txt 20 || {
  adb exec-out screencap -p >qa/04-menu-attempt.png; exit 1;
}
sleep 8
adb exec-out screencap -p >qa/04-main-menu.png
wait_for_game 'V4 menu atlas redmenu: 23 frames' qa/red.txt 5
cap() { adb exec-out screencap -p >"qa/$1.png"; }
tap 550 380
wait_for_game 'V4 Freeplay: create complete' qa/freeplay.txt 24
grep -F '[v4-test] Freeplay songs available: 55' qa/freeplay.txt
sleep 9
cap 05-freeplay-unlocked
section() {
  local idx=$1 direction=$2
  for trial in 1 2 3; do
    if [[ "$direction" == right ]]; then
      adb shell input touchscreen swipe 290 410 670 410 620
    else
      adb shell input touchscreen swipe 670 410 290 410 620
    fi
    sleep 4
    adb logcat -b all -d >"qa/section-$idx.txt"
    if grep -Eq "source/AmongFreeplayState.hx:[0-9]+: $idx 18" "qa/section-$idx.txt"; then
      sleep 6
      cap "06-section-$idx"
      return 0
    fi
  done
  cap "06-section-$idx-failed"
  return 1
}
scroll_to() {
  local portrait=$1 direction=$2
  for trial in 1 2 3; do
    if [[ "$direction" == next ]]; then
      adb shell input touchscreen swipe 440 420 440 180 650
    else
      adb shell input touchscreen swipe 440 180 440 420 650
    fi
    sleep 4
    adb logcat -b all -d >"qa/portrait-$portrait.txt"
    if grep -Eq "source/AmongFreeplayState.hx:[0-9]+: $portrait$" "qa/portrait-$portrait.txt"; then return 0; fi
  done
  cap "07-$portrait-selection-failed"
  return 1
}
back_one() {
  local before now
  adb logcat -b all -d >qa/step-before.txt
  before=$(grep -Ec 'source/AmongFreeplayState.hx:[0-9]+: [a-z]+$' qa/step-before.txt || true)
  adb shell input touchscreen swipe 440 180 440 420 650
  for ((attempt=0;attempt<8;attempt++)); do
    sleep 1
    adb logcat -b all -d >qa/step-after.txt
    now=$(grep -Ec 'source/AmongFreeplayState.hx:[0-9]+: [a-z]+$' qa/step-after.txt || true)
    if (( now > before )); then sleep 3; return 0; fi
  done
  return 1
}
case "$SONG" in
  o2) section 1 right; section 2 right ;;
  danger|double-kill)
    section 1 right; scroll_to monotone previous; scroll_to finale previous
    back_one; back_one
    if [[ "$SONG" == danger ]]; then back_one; fi ;;

  who) section 8 left; section 7 left; scroll_to who next ;;
  top-10) section 8 left; scroll_to top previous ;;
  voting-time) section 1 right; section 2 right; scroll_to warchief next ;;
  boiling-point) section 1 right; scroll_to bpmar next ;;
  torture) section 8 left; scroll_to torture next ;;
  sussus-moogus) grep -Eq 'source/AmongFreeplayState.hx:[0-9]+: red$' qa/freeplay.txt ;;
  *) exit 2 ;;
esac
cap 08-song-selected
tap 260 275
sleep 5
cap 09-difficulty
tap 480 315
song_pid=$(adb shell pidof -s "$PKG" | tr -d '\r')
test -n "$song_pid"

song_name="$(echo "$SONG" | sed 's/-/[- ]/g')"
for poll in $(seq 1 135); do
  adb logcat --pid="$song_pid" -b all -d >qa/level.txt
  if grep -Eqi "\[v4-qa\] song started: $song_name$" qa/level.txt; then
    if [[ "$SONG" == o2 ]]; then
      grep -F 'V4 Android chart: assets/data/o2/o2-hard.json' qa/level.txt
      for stem in Inst Voices; do
        grep -Fi "[v4-level] original audio ready: assets/songs/o2/$stem.ogg" qa/level.txt
      done
      grep -F 'assets/data/O2/events.json' qa/level.txt
    fi
    cap "10-$SONG-gameplay"
    adb shell input touchscreen swipe 120 175 120 175 110
    adb shell input touchscreen swipe 120 175 120 175 110
    sleep 1
    cap "11-$SONG-gameplay"
    test "$(adb shell pidof -s "$PKG" | tr -d '\r')" = "$song_pid"
    if cmp -s "qa/10-$SONG-gameplay.png" "qa/11-$SONG-gameplay.png"; then echo "Gameplay frames did not change" >&2; exit 1; fi
    adb shell dumpsys activity activities >qa/window.txt
    grep -E '(mResumedActivity|topResumedActivity).*io\.vsimpostor\.v4\.clean20' qa/window.txt
    adb logcat --pid="$song_pid" -b all -d >qa/final-gameplay.txt
    grep -F '[v4-test] lane press' qa/final-gameplay.txt
    if grep -Ei 'Missing original Android|Could not decode original Android|Error compiling fragment shader|no matching overloaded function found|Fatal signal' qa/final-gameplay.txt; then exit 1; fi
    sha256sum qa/10-*.png qa/11-*.png
    exit 0
  fi
  if ! adb shell pidof "$PKG" >/dev/null || grep -Fq '[v4-qa] song started:' qa/level.txt; then break; fi
  sleep 1
done
echo "Missing exact start marker: $SONG" >&2
exit 1
