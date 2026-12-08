#!/usr/bin/env bash
# Run only on a disposable, already-booted emulator after the exact signed APK is installed.
set -euo pipefail
: "${ANDROID_SERIAL:?set the single disposable emulator serial}"
: "${STORY_SONG:?set source fixture's sanitized Story song ID}"
: "${FREEPLAY_SONG:?set source fixture's sanitized Freeplay song ID}"
: "${STORY_STEPS:?set space-separated validated gestures: left right up down}"
: "${STORY_PICK:?set logical ship/node tap coordinates as X,Y}"
: "${FREEPLAY_PICK:?set logical song card tap coordinates as X,Y}"
: "${APK:?set the signed APK path used by the workflow adb install}"
: "${APK_SHA:?set the SHA-256 independently verified before adb install}"
PKG=${PKG:-io.vsimpostor.legacy.android}
OUT=${OUT:-qa-evidence}
[[ $ANDROID_SERIAL =~ ^emulator-[0-9]+$ && $APK_SHA =~ ^[a-f0-9]{64}$ && $STORY_SONG =~ ^[a-z0-9_-]+$ && $FREEPLAY_SONG =~ ^[a-z0-9_-]+$ ]]
printf '%s  %s\n' "$APK_SHA" "$APK" | sha256sum --check --status
mkdir -p "$OUT"
A() { timeout 15 adb -s "$ANDROID_SERIAL" "$@"; }
pid() { A shell pidof "$PKG" | tr -d '\r'; }
live() {
  [[ $(pid) == "$case_pid" ]] || return 1
  local activities
  activities=$(A shell dumpsys activity activities) || return 1
  grep -E 'mResumedActivity|topResumedActivity' <<<"$activities" | grep -F "$PKG/" >/dev/null
}
logs() { A logcat -d -v brief --pid="$case_pid" >"$dir/app-log.txt"; }
wait_for() {
  local marker=$1 until=$((SECONDS+${2:-30}))
  while ((SECONDS < until)); do
    [[ $(pid) == "$case_pid" ]] || { echo "PID changed waiting for $marker"; return 1; }
    logs || return 1
    if grep -F "$marker" "$dir/app-log.txt" >/dev/null; then return 0; fi
    sleep 1
  done
  echo "Timed out: $marker" >&2
  return 1
}
capture() {
  live || return 1
  A exec-out screencap -p >"$dir/$1.png" || return 1
  local dims
  dims=$(python3 - "$dir/$1.png" <<'PY'
import struct,sys
with open(sys.argv[1],'rb') as f:
    chunk=f.read(24)
assert len(chunk)==24 and chunk[:8]==b'\x89PNG\r\n\x1a\n' and chunk[12:16]==b'IHDR'
w,h=struct.unpack('>II',chunk[16:24])
assert w>h>0
print(w,h)
PY
  ) || return 1
  read -r W H <<<"$dims"
  live || return 1
  printf '%s %s pid=%s\n' "$(date -u +%FT%TZ)" "$1" "$case_pid" >>"$dir/checkpoints.txt"
}
swipe() { A shell input touchscreen swipe "$((W*$1/1280))" "$((H*$2/720))" "$((W*$3/1280))" "$((H*$4/720))" "$5"; }
tap() { swipe "$1" "$2" "$1" "$2" 110; }
point() {
  [[ $1 =~ ^([0-9]{1,4}),([0-9]{1,4})$ ]] || return 1
  local x=$((10#${BASH_REMATCH[1]})) y=$((10#${BASH_REMATCH[2]}))
  (( x<1280 && y<720 )) || return 1
  tap "$x" "$y"
}
case_body() {
  A shell am force-stop "$PKG" || return 1
  local cleared attempt
  cleared=$(A shell pm clear "$PKG") || return 1
  grep -q Success <<<"$cleared" || return 1
  A logcat -c || return 1
  A shell am start -W -n "$PKG/$PKG.MainActivity" >"$dir/launch.txt" || return 1
  case_pid=
  for attempt in {1..30}; do
    case_pid=$(pid || true)
    [[ $case_pid =~ ^[0-9]+$ ]] && live && break
    sleep 1
  done
  [[ $case_pid =~ ^[0-9]+$ ]] && live || return 1
  # Splash and asynchronously initialized warning may not be rendered in the first frame.
  sleep "${LEGACY_WARNING_SETTLE:-10}"
  capture 01-warning || return 1
  tap 640 "$warn_y" || return 1
  sleep 2
  # First touch skips opening video if present. Then gate actual title readiness.
  tap 640 360 || return 1
  wait_for 'LegacyQA:title-ready' 40 || return 1
  capture 02-title || return 1
  tap 1090 660 || return 1
  sleep 1
  logs || return 1
  if ! grep -qF 'LegacyQA:main-ready' "$dir/app-log.txt"; then tap 1090 660 || return 1; fi
  wait_for 'LegacyQA:main-ready' 25 || return 1
  capture 03-main || return 1
  sleep 3 # Allow the original main-menu entry animation to finish.
  if [[ $mode == story ]]; then
    tap 640 410 || return 1
    wait_for 'LegacyBoot:story:camera-ready' || return 1
    capture 04-story || return 1
    local direction
    for direction in $STORY_STEPS; do
      case "$direction" in
        left) swipe 800 475 450 475 340 ;;
        right) swipe 450 475 575 475 340 ;;
        up) swipe 900 510 900 260 340 ;;
        down) swipe 900 260 900 510 340 ;;
        *) return 1 ;;
      esac || return 1
      sleep 2
    done
    wait_for "LegacyQA:story-node:${STORY_NODE:-week1}" 8 || return 1
    capture 05-story-selected || return 1
    point "$STORY_PICK" || return 1
    wait_for 'LegacyBoot:story:before-chart' 30 || return 1
    wait_for "LegacyQA:story-chart:$song" 30 || return 1
  else
    tap 640 477 || return 1
    wait_for 'LegacyBoot:freeplay:initial-section-ready' || return 1
    capture 04-freeplay || return 1
    point "$FREEPLAY_PICK" || return 1
    if [[ ${FREEPLAY_EXPECT_LOCKED:-0} == 1 ]]; then
      wait_for "LegacyQA:freeplay-locked:$song" 15 || return 1
      capture 05-freeplay-locked || return 1
      echo "EXPECTED LOCK $song on fresh Freeplay save; no song launch or gameplay claim."
      return 0
    fi
    wait_for 'LegacyBoot:freeplay:before-chart' 30 || return 1
    wait_for "LegacyQA:freeplay-chart:$song" 30 || return 1
  fi
  wait_for 'LegacyBoot:play:stage-built' 50 || return 1
  wait_for 'LegacyBoot:play:audio-populated' 50 || return 1
  wait_for "LegacyQA:song-start:$mode:$song" 60 || return 1
  capture 06-song-start || return 1
  wait_for "LegacyQA:song-progress:$mode:$song" 15 || return 1
  capture 07-song-progress || return 1
  if cmp -s "$dir/06-song-start.png" "$dir/07-song-progress.png"; then echo 'Frames are identical'; return 1; fi
  printf '%s (%s): named song start and progress passed; frames require visual review; hit not tested.\n' "$mode" "$song"
}
run_case() {
  local mode=$1 song=$2 warn_y=$3 dir="$OUT/$1" case_pid= W= H= rc=0
  mkdir -p "$dir"
  case_body || rc=$?
  if (( rc )); then
    A exec-out screencap -p >"$dir/failure.png" || true
    [[ ! ${case_pid:-} =~ ^[0-9]+$ ]] || logs || true
    printf 'FAIL %s (%s); inspect %s\n' "$mode" "$song" "$dir" >&2
  fi
  A logcat -b crash -d >"$dir/crash.txt" || true
  A shell dumpsys activity exit-info "$PKG" >"$dir/exits.txt" || true
  return "$rc"
}
printf 'exact APK SHA-256: %s\n' "$APK_SHA" | tee "$OUT/verified-apk.txt"
status=0
run_case story "$STORY_SONG" 414 || status=1
run_case freeplay "$FREEPLAY_SONG" 355 || status=1
exit "$status"
