#!/usr/bin/env bash
# For an optional computer + adb setup. A phone-only install needs no script.
set -euo pipefail
if (( $# != 2 )); then
  printf 'Usage: %s <APK path> <build key or release SHA-256>\n' "$0" >&2
  exit 2
fi
here="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
if [[ "$2" =~ ^[0-9a-fA-F]{64}$ ]]; then check=--sha256; else check=--build; fi
python3 "$here/verify-apk.py" "$1" "$check" "$2"
command -v adb >/dev/null || { echo 'Install Android SDK Platform-Tools first.' >&2; exit 1; }
mapfile -t ready < <(adb devices | awk '$2 == "device" {print $1}')
if (( ${#ready[@]} != 1 )); then
  echo 'Connect exactly one unlocked Android device and approve its USB debugging prompt.' >&2
  exit 1
fi
if ! adb -s "${ready[0]}" shell getprop ro.product.cpu.abilist | grep -q 'arm64-v8a'; then
  echo 'The connected device does not report ARM64 support.' >&2
  exit 1
fi
# Never uninstall an existing copy or delete its app data.
adb -s "${ready[0]}" install -r "$1"
