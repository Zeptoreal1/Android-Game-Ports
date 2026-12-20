# Building the .geode without GitHub Actions or the Android NDK

GitHub Actions on this account refuses jobs, and the cloud machine used for development
cannot reach dl.google.com (NDK) or the Geode index. This is the recipe that produced the
released `.geode` files. It runs on Ubuntu 24.04 x86_64. Paths below use `$AXIOM_TC` for the
toolchain root.

1. Compiler: `apt install clang-20 lld-20 llvm-20 cmake ninja-build`. Copy clang 20's resource
   directory to `$AXIOM_TC/resource` (compiler-rt builtins go there in step 4).
2. Headers: clone `aosp-mirror/platform_bionic` and copy `libc/include`, `libc/kernel/uapi`
   and `libc/kernel/android/uapi` into `$AXIOM_TC/sysroot/usr/include`, with
   `uapi/asm-arm64` copied to `usr/include/aarch64-linux-android/asm`. Add `android/log.h`
   (from `platform_system_core`), the Khronos `GLES2/` + `KHR/` headers and a `jni.h`.
3. Stub libraries: `python3 stubgen.py <bionic>/libc/libc.map.txt 23` (same for libm, libdl)
   writes a C stub and a version script; build each as a shared library into
   `sysroot/usr/lib/aarch64-linux-android/23/`. libGLESv2 and liblog stubs are plain C files
   with the functions used. `crtbegin_so.o` / `crtend_so.o` are compiled from bionic's
   `libc/arch-common/bionic` sources with `-D__ASSEMBLY__ -DPLATFORM_SDK_VERSION=23`.
4. Runtimes: from `llvm-project` tag `llvmorg-20.1.8`, build compiler-rt builtins and
   libunwind + libc++abi + libc++ for `aarch64-linux-android23` with ABI namespace `__ndk1`
   and soname `libc++_shared.so` (the name GD ships), then make `libc++.so` a linker script
   `INPUT(-lc++_shared)`. Add an empty `libstdc++exp.a` (Geode's arc links it on "Linux").
5. Geode: clone `geode-sdk/geode` at `v6.1.0`, unpack
   `github.com/geode-sdk/geode/releases/download/v6.1.0/geode-v6.1.0-android64.zip` into
   `bin/6.1.0/`, and build the Geode CLI 4.0.2 with `cargo install --git https://github.com/geode-sdk/cli`.
6. Build:

```
GEODE_SDK=/path/to/geode cmake -S axiom -B build -G Ninja \
  -DCMAKE_TOOLCHAIN_FILE=axiom/toolchain/android-arm64.cmake -DAXIOM_TC=$AXIOM_TC \
  -DCMAKE_BUILD_TYPE=Release -DGEODE_TARGET_PLATFORM=Android64 -DANDROID=1 \
  -DANDROID_PLATFORM=android-23 -DGEODE_DONT_INSTALL_MODS=ON
ninja -C build        # writes build/axiom.performance.geode
```

The link uses `--no-undefined`, so every symbol the mod imports must exist in GD's
`libcocos2dcpp.so` link stub, the real `Geode.android64.so`, or the stubs above.
With the NDK installed, the normal Geode route (`geode build -p android64`) works too.
