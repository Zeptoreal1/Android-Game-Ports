#!/usr/bin/env bash
# Installs Haxe, Neko and every pinned haxelib the engine needs into $CNE_TOOLS.
# Prints the environment to source afterwards. Safe to re-run.
set -euo pipefail
here="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=pins.env
source "$here/pins.env"
: "${CNE_TOOLS:?Set CNE_TOOLS to a writable directory}"
mkdir -p "$CNE_TOOLS"/{haxe,neko,libs,src}

fetch() { curl -fsSL --retry 3 --retry-delay 5 "$@"; }

if [[ ! -x "$CNE_TOOLS/haxe/haxe" ]]; then
  fetch "https://github.com/HaxeFoundation/haxe/releases/download/$HAXE_VERSION/haxe-$HAXE_VERSION-linux64.tar.gz" | tar -xz --strip-components=1 -C "$CNE_TOOLS/haxe"
fi
if [[ ! -x "$CNE_TOOLS/neko/neko" ]]; then
  fetch "https://github.com/HaxeFoundation/neko/releases/download/$NEKO_TAG/neko-$NEKO_VERSION-linux64.tar.gz" | tar -xz --strip-components=1 -C "$CNE_TOOLS/neko"
fi
export PATH="$CNE_TOOLS/haxe:$CNE_TOOLS/neko:$PATH" LD_LIBRARY_PATH="$CNE_TOOLS/neko${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}" NEKOPATH="$CNE_TOOLS/neko" HAXE_STD_PATH="$CNE_TOOLS/haxe/std"
haxelib setup "$CNE_TOOLS/libs" >/dev/null

for spec in $CNE_HAXELIBS; do
  name="${spec%%/*}" version="${spec#*/}"
  if [[ ! -d "$CNE_TOOLS/libs/$name/${version//./,}" ]]; then
    fetch "https://lib.haxe.org/p/$name/$version/download/" -o "$CNE_TOOLS/pkg.zip"
    haxelib install "$CNE_TOOLS/pkg.zip" --skip-dependencies --quiet
    rm "$CNE_TOOLS/pkg.zip"
  fi
  haxelib set "$name" "$version" --always >/dev/null
done

while IFS='|' read -r name repo commit; do
  [[ -n "$name" ]] || continue
  dir="$CNE_TOOLS/src/$name"
  if [[ "$(git -C "$dir" rev-parse HEAD 2>/dev/null || true)" != "$commit" ]]; then
    rm -rf "$dir"
    git init -q "$dir"
    git -C "$dir" remote add origin "$repo"
    git -C "$dir" fetch -q --depth 1 origin "$commit"
    git -C "$dir" checkout -q --detach FETCH_HEAD
  fi
  haxelib dev "$name" "$dir" >/dev/null
done <<< "$CNE_GIT_LIBS"

# lime needs its native submodules (SDL, OpenAL, cairo, ...) to rebuild Android libraries.
if [[ "${CNE_LIME_SUBMODULES:-1}" == 1 ]]; then
  git -C "$CNE_TOOLS/src/lime" submodule update -q --init --depth 1 --jobs 6
  # The Android build of SDL_image compiles libwebp, a nested submodule.
  git -C "$CNE_TOOLS/src/lime/project/lib/sdl_image" submodule update -q --init --depth 1 external/libwebp
fi

# Build the hxcpp and lime command-line tools from the pinned sources.
if [[ ! -f "$CNE_TOOLS/src/hxcpp/tools/hxcpp/.built" ]]; then
  (cd "$CNE_TOOLS/src/hxcpp/tools/hxcpp" && haxe compile.hxml && touch .built)
fi
if [[ ! -f "$CNE_TOOLS/src/lime/tools/.built" ]]; then
  (cd "$CNE_TOOLS/src/lime/tools" && haxe tools.hxml && haxe run.hxml && touch .built)
fi

# Every lime command runs with -nocffi, so its tools need no host native library.

echo "Toolchain ready in $CNE_TOOLS"
haxelib list | sed 's/^/  /'
