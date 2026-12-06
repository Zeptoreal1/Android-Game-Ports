#!/usr/bin/env bash
# Applies the two source patches to an existing clean VS Impostor V4 checkout.
set -euo pipefail
if (( $# != 1 )); then printf 'Usage: %s <clean-upstream-checkout>\n' "$0" >&2; exit 2; fi
here="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
cd -- "$1"
upstream=56e5fed954e8b3688529338422484c7a6896fd0c
[[ "$(git rev-parse HEAD)" == "$upstream" ]] || { echo "Expected upstream commit $upstream." >&2; exit 1; }
[[ -z "$(git status --porcelain)" ]] || { echo 'The source checkout must be clean before applying patches.' >&2; exit 1; }
git apply --check "$here/impostor-v4-android.patch" "$here/impostor-v4-warning-touch.patch"
git apply "$here/impostor-v4-android.patch" "$here/impostor-v4-warning-touch.patch"
echo 'Applied the original V4 Android port and the touch warning fix.'
