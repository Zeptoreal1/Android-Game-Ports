# Build, source, and test evidence

[Back to Android Game Ports](../README.md)

## Files in this repository

| Path | Purpose |
| :--- | :--- |
| [`impostor-v4-clean-build.sh`](../impostor-v4-clean-build.sh) | Linux CI build and packaging script on the default branch. In-progress fixes live on the test branch until verified. |
| [`impostor-v4-clean.patch`](../impostor-v4-clean.patch) | Original V4 Android changes, including native build integration and touch input. |
| [`OpeningVideo.java`](../OpeningVideo.java) | Android playback bridge for the original intro. |
| [`apply-v4-patches.sh`](../apply-v4-patches.sh) | Helper for the two earlier source patches, not the complete current CI build. |
| [`verify-apk.py`](../verify-apk.py) and [`install-apk.sh`](../install-apk.sh) | Verify an APK with its matching checksum and optionally install it from a computer. |
| [`impostor-v4-menu-repair`](https://github.com/Zeptoreal1/Android-Game-Ports/tree/impostor-v4-menu-repair) | Work in progress. Contains the recent Android menu and asset-loading changes. |

## Source baseline

Upstream repository: [Clowfoe/IMPOSTOR-UPDATE](https://github.com/Clowfoe/IMPOSTOR-UPDATE). Upstream commit: `56e5fed954e8b3688529338422484c7a6896fd0c`.

The native Android build uses Haxe, HaxeFlixel, Lime, OpenFL, hxcpp, the Android SDK and NDK, and a signing key for the candidate. The exact versions and packaging steps are kept in the matching build script. This is not a WebView or a converted Windows executable.

The future **`Impostor V4 Source/`** directory is reserved for the verified port. It should include the buildable project or clearly documented upstream asset setup, Android-specific code, dependency pins, original credits, and safe signing instructions. Don’t commit private keys, passwords, or APKs into Git history.

## How to read test results

- **Compiled:** the Android native build and packaging finished.
- **Signed:** the APK signature passed verification. It can still fail to install or run on a phone.
- **Menu verified:** the actual screen stayed on screen in the emulator. A log line that says the menu was created is not sufficient if Android returns home right after.
- **Gameplay verified:** the chart started and actual gameplay frames were captured. Test Story and Freeplay separately.
- **Device verified:** report the exact physical phone and Android version. Emulator results are not physical-device results.

Before a release is marked playable, check installation, both flashing-warning choices, original video playback and skip, centered main menu with Red and Green, Story and Freeplay song starts, touch lanes, and settings/back navigation. Attach only screenshots from the exact tested APK, with any hitbox overlays clearly labeled.
