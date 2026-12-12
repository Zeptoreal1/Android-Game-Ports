# Codename Engine for Android

An unofficial Android (arm64) build of [Codename Engine](https://github.com/CodenameCrew/CodenameEngine), the Friday Night Funkin' engine by CodenameCrew, with touch controls so it plays on a phone. It is built from the engine developers' own mobile branch, `al-mobile`, at a pinned commit, plus a small scripted set of compatibility fixes and the V-Slice note skin. Nothing is pre-built or copied from other ports.

## Status (2026-12-11)

| Check | Result |
| :--- | :--- |
| First test build (port of `main`, own touch code) | **Crashed on open** on a tester's phone. No log was available, so the cause is unknown. That approach was replaced by the one below. |
| `al-mobile` + fixes type-check for Android | Passed |
| Full native build → signed arm64 APK | Passed in a Linux cloud container (build r4, 2026-12-12): 205 MB, package `io.androidgameports.codename`, target SDK 36, V-Slice note atlas and crash reporter included, SHA-256 `f91e9316921c989340edbb12ae0ce5ac33893c796416efd6b04bbd04b49043b0` |
| GitHub Actions build and emulator test | **Not run.** GitHub refused to start the job because of the account's billing/spending limit. The workflow is ready. |
| Runs on a phone or emulator | **Crashes on open** on a tester's phone (builds r2 and r3, 2026-12-12), right after granting "All files access" and on every later launch. r3's reporter didn't trigger, so that exit isn't one Android labels a crash. r4 detects any run that dies within 30 s and records a live log. Software emulation here (x86_64 image, arm64 translation, no KVM) was tried: system_server died repeatedly while installing the APK. |

## What you get

- The upstream engine and its bundled base game: title, menus, Story Mode, Freeplay, options, credits, songs, charts, scripts and videos.
- **Touch controls**, from the engine developers' `al-mobile` branch (`source/funkin/mobile/`):
  - **In a song:** visible full-height **hitboxes**, one lane per strum (default opacity 30%). Options → Mobile can switch to buttons, arrows or a D-pad, and can change hitbox opacity, scale, position, haptics and scroll.
  - **Menus:** tap and swipe gestures, plus an optional on-screen pad.
  - **Android Back** is trapped by the game rather than closing it.
- **V-Slice arrows:** notes, strums (static, press and confirm) and hold trails come from FNF V-Slice's own art (`FunkinCrew/Funkin.assets`, pinned commit, SHA-256 checked). `make-vslice-notes.py` repacks them into Codename's default note atlas. Note splashes stay Codename's own.
- **Crash reporter** (`android-java/`): every run writes its live logcat to `Android/media/io.androidgameports.codename/game-log.txt`, and a heartbeat. If the previous run died within 30 seconds, or Android recorded a crash, the next launch opens a report screen instead of the game. It shows Android's exit reason, the decoded native backtrace (tombstone) and the game's recent logcat, with **Copy report**, **Share** and **Start game** buttons. The report is also saved as `crash-report.txt` in `Internal storage/CodenameEngine/logs/` (with "All files access") and in `Android/media/io.androidgameports.codename/`. It runs in its own process and needs no PC or permissions.
- **Mods:** with "All files access" granted (the game asks once), the folder is `/storage/emulated/0/CodenameEngine/` with `mods/` and `addons/`. Without it, the game uses its app media folder under `Android/media/`.

## How it works

| File | Purpose |
| :--- | :--- |
| `pins.env` | Exact commits of the engine (`al-mobile`) and of every fork its `building/libs.xml` installs (hxcpp, lime, openfl, flixel, funkin-modchart, …) |
| `setup-toolchain.sh` | Installs Haxe 4.3.7, Neko and those pinned libraries |
| `patch-libs.py` | Fixes Android-only compile and link errors in the forks |
| `apply-android.py` | Makes `al-mobile` compile with the published forks and sets package, icons and signing. Every edit must match exactly once, so a moved upstream line fails the build. |
| `make-vslice-notes.py` | Builds the V-Slice note atlas |
| `android-java/` | On-phone crash reporter (Application hook, report screen, tombstone decoder) |
| `build-android.sh` | Runs the full build and produces a signed APK |
| `ci/emulator-test.sh` | Boot smoke test: launch, title, touches and Back, with screenshots |

### Engine changes (`apply-android.py`)

`al-mobile` was built against library changes that were never published. To compile with the public forks:

1. `hscript.Config.isBlocked` is added; the current hscript-improved calls it.
2. `HScript.importFailedCallback` takes hscript-improved's new third argument.
3. `BootStatus` no longer reads `Shader.__lastProgramError`, an unpublished OpenFL field.
4. The unused `format` haxelib is dropped. With it defined, the pinned Lime compiles a broken PNG path.
5. Target SDK 35 → 36, because SDL3's Java code in the pinned Lime calls an API 36 method.
6. The crash reporter is copied into `android/src`, registered as the app's `Application` class, and its report screen is declared in its own process.
7. Project: package `io.androidgameports.codename` (so it can't collide with an official build), arm64 only, launcher icons made with Pillow.

### Fork fixes (`patch-libs.py`)

- `cne-openfl`: a self-referencing variable in the mobile-only BGRA texture branch.
- `cne-lime`: `glClearDepth` is desktop GL; GLES uses `glClearDepthf`.
- `cne-lime`: the ImGui OpenGL3 backend calls GLES 3 functions, so Android links `libGLESv3` instead of `libGLESv2`.
- `cne-lime`: the native ImGui debug overlay is left out of Android builds. It initialises with desktop GLSL (`#version 150`), which GLES rejects, so the first frame aborted with `ImGui_ImplOpenGL3_CreateDeviceObjects() failed!`. This was the crash on open, found with the on-phone crash reporter (Samsung SM-A075F, 2026-12-12).
- `cne-lime`: the SDL_image `libwebp` nested submodule is fetched (in `setup-toolchain.sh`).

## Building

GitHub Actions does this on every push that touches `codename-engine/` (see `.github/workflows/codename-engine-android.yml`). The **build** job produces the `codename-engine-android-arm64` artifact, a ZIP with the APK, `SHA256.txt` and `BUILD-INFO.txt`. The **emulator** job then boots that exact APK, touches it and uploads screenshots and logs.

To build locally on Linux with an Android SDK (cmdline-tools) and JDK 17+:

```bash
ANDROID_HOME=~/Android/Sdk bash codename-engine/build-android.sh
# -> output/Codename-Engine-Android-arm64.apk
```

The first build compiles the lime native libraries and the whole engine to C++. That takes a while; later builds reuse the compiled objects.

### Signing

Without a key, each build is signed with a one-off key, so a new build can't be installed over an older one: uninstall the old one first, which also clears its saves. To keep updates installable, add two repository secrets: `CNE_ANDROID_KEYSTORE_B64` (a base64 PKCS12 keystore with key alias `cne`) and `CNE_ANDROID_KEYSTORE_PASSWORD`.

## Credits

[Codename Engine](https://github.com/CodenameCrew/CodenameEngine) by CodenameCrew and contributors (Apache-2.0). Friday Night Funkin' by [The Funkin' Crew](https://github.com/FunkinCrew/Funkin). This is an unofficial private test build; follow the upstream license and asset terms.
