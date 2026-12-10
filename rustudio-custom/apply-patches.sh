#!/usr/bin/env bash
# Fetch rustudio at the pinned commit and apply this repo's patches in order.
#   rustudio-custom/apply-patches.sh <destination-dir>
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
DEST=${1:?usage: apply-patches.sh <destination-dir>}
# shellcheck source=/dev/null
. "$HERE/UPSTREAM"

if [ -e "$DEST" ]; then
    echo "destination already exists: $DEST" >&2
    exit 1
fi
mkdir -p "$DEST"
git -C "$DEST" init -q
git -C "$DEST" remote add origin "$REPO"
git -C "$DEST" fetch -q --depth 1 origin "$SHA"
git -C "$DEST" -c advice.detachedHead=false checkout -q FETCH_HEAD
test "$(git -C "$DEST" rev-parse HEAD)" = "$SHA"

shopt -s nullglob
for p in "$HERE"/patches/*.patch; do
    echo "==> applying $(basename "$p")"
    git -C "$DEST" apply --whitespace=nowarn "$p"
done
echo "==> rustudio $SHA patched in $DEST"
