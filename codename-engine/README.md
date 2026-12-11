# Codename Engine for Android

An unofficial Android (arm64) build of [Codename Engine](https://github.com/CodenameCrew/CodenameEngine), the Friday Night Funkin' engine by CodenameCrew, with touch controls so it plays on a phone. It's built from the pinned upstream source plus a small, scripted set of Android changes. Nothing is pre-built or copied from other ports.

## Status (2026-12-11)

| Check | Result |
| :--- | :--- |
| Engine and port code type-check for Android | Passed (the whole engine with `-D android -D mobile`) |
| Full native build → signed arm64 APK | Passed in a Linux cloud container: 334 MB, package `io.androidgameports.codename`, all 906 upstream asset files packaged, 16 KB-aligned native libraries |
| GitHub Actions build and emulator test | **Not run.** GitHub refused to start the job because of the account's billing/spending limit. The workflow is ready; it starts on the next push once billing is fixed. |
| Runs on a phone or emulator | **Not verified yet.** No emulator was available, so launch, touch controls and gameplay are still untested. Treat the APK as a test candidate. |

## What you get

- The upstream engine and its bundled base game: title, menus, Story Mode, Freeplay, options, credits, songs, charts, scripts and videos.
- **Touch controls** (`mobile/TouchControls.hx`):
  - **In a song:** the screen is split into invisible full-height lanes, one per strum. Four lanes for normal charts, or as many as the strumline has for extra-key mods. A held lane glows faintly. Touches feed the strumline directly, so they work regardless of keybinds and also reach mod scripts' `onInputUpdate`. The pause button is in the top-right corner.
  - **Everywhere else:** a D-pad plus ✓ (confirm) and ✕ (back) buttons in the bottom corners. They press the player's own bound keys, so upstream menus, softcoded states and mod states respond as they would to a keyboard. Menus that accept clicks (main menu, Freeplay) can also be tapped directly.
  - **Android Back:** acts as back in menus and pauses a song. It no longer sends the app to the background.
  - The overlay hides in the editors, which are mouse-driven, and after a hardware keyboard is used.
- **Mods:** the app's folder is `Android/data/io.androidgameports.codename/files/`. Put mods in `mods/` and addons in `addons/` there, as on desktop.

## How it works

| File | Purpose |
| :--- | :--- |
| `pins.env` | Exact commits of the engine and of every fork its `building/libs.xml` installs (hxcpp, lime, openfl, flixel, …) |
| `setup-toolchain.sh` | Installs Haxe 4.3.7, Neko and those pinned libraries |
| `patch-libs.py` | Fixes Android-only compile and link errors in the forks (their CI builds desktop only) |
| `apply-android.py` | Applies the port to a clean engine checkout. Every edit must match exactly once, so a moved upstream line fails the build. |
| `mobile/*.hx` | Port code: touch controls, first-launch asset setup, logcat logging |
| `build-android.sh` | Runs the full build and produces a signed APK |
| `ci/emulator-test.sh` | Uses touch only to go from launch into a song, with screenshots |

### Engine changes (`apply-android.py`)

1. **Storage.** Upstream's Android branch imports `extension-androidtools`, which isn't in `libs.xml`, and uses an undefined `VERSION`, so it doesn't compile. The port sets the working folder to the app's external files directory through Lime's JNI instead.
2. **Assets.** The engine reads `./assets/` from disk (folder listing for song and character lists, and video playback both need real files), but on Android those files sit inside the APK. On the first launch of each build, they are copied to app storage behind a progress bar (`AndroidAssets.hx`). After that the engine runs exactly as it does on desktop. User mods are never overwritten.
3. **Touch.** The overlay is added above the game. One line in `StrumLine.updateInput` merges touch lanes into the player's input.
4. **Logs.** Engine logs go to logcat (tag `CodenameEngine`). Upstream printed them to stdout, which Android discards.
5. **Console.** Two ImGui-typed static blocks in `ConsoleUI.hx` are guarded with `#if IMGUI_ENABLED`, since ImGui exists only on desktop.
6. **Project.** Package `io.androidgameports.codename` (so it can't collide with an official build), arm64 only.

### Fork fixes (`patch-libs.py`)

- `cne-openfl`: a self-referencing variable in the mobile-only BGRA texture branch.
- `cne-lime`: `glClearDepth` is desktop GL; GLES uses `glClearDepthf`.
- `cne-lime`: the ImGui OpenGL3 backend calls GLES 3 functions, so Android links `libGLESv3` instead of `libGLESv2`.
- `cne-lime`: the SDL_image `libwebp` nested submodule is fetched (in `setup-toolchain.sh`).

## Building

GitHub Actions does this on every push that touches `codename-engine/` (see `.github/workflows/codename-engine-android.yml`). The **build** job produces the `codename-engine-android-arm64` artifact, a ZIP with the APK, `SHA256.txt` and `BUILD-INFO.txt`. The **emulator** job then plays that exact APK with touch input and uploads screenshots and logs.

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
