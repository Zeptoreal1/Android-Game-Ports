#!/usr/bin/env bash
# Runs the batch-culling tests twice: the scalar path on the host, and the NEON path as a
# static aarch64 binary under qemu-user (apt: qemu-user, clang, lld).
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
out="$(mktemp -d)"
CXX="${CXX:-clang++}"
"$CXX" -std=c++20 -O2 -I"$here/../src" "$here/cull_test.cpp" -o "$out/cull_host"
"$out/cull_host"
if command -v qemu-aarch64 >/dev/null; then
    "$CXX" -std=c++20 -O2 --target=aarch64-linux-gnu -fuse-ld=lld -static -I"$here/../src" \
        "$here/cull_test.cpp" -o "$out/cull_arm64"
    qemu-aarch64 "$out/cull_arm64"
else
    echo "qemu-aarch64 not found: NEON path not run" >&2
fi
