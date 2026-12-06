# Android Game Ports

Private downloads and build notes for Android game ports. This repository hosts signed APKs for personal testing. Each game has its own release, compatibility notes and download. These are unofficial ports, not upstream releases.

## Downloads

Sign in to GitHub, open a release below, and download the **.apk** under **Assets**. The automatically generated “Source code” archives are not installers.

| Game | Start here | Notes |
| --- | --- | --- |
| **VS Impostor V4** | [Title Handoff Fix](https://github.com/Zeptoreal1/Android-Game-Ports/releases/tag/impostor-v4-android-title-fix5) | Original 2023 V4, not Legacy. Original opening via Android’s video player, animated warning choices, invisible touch lanes and optional V-Slice notes. ARM64 test build; phone playback is not yet verified. |
| **QT Rewired 2.1.0** | [Android Compatibility](https://github.com/Zeptoreal1/Android-Game-Ports/releases/tag/v2.1.0-android-compat) | ARM64, Android 9 or newer. Installs separately from the original build. The original is [still available](https://github.com/Zeptoreal1/Android-Game-Ports/releases/tag/v2.1.0-android). |

[All releases](https://github.com/Zeptoreal1/Android-Game-Ports/releases) · [Touch Fix 2 archive](https://github.com/Zeptoreal1/Android-Game-Ports/releases/tag/impostor-v4-android-touch-fix2) · [Impostor V4 Test 1 archive](https://github.com/Zeptoreal1/Android-Game-Ports/releases/tag/impostor-v4-android-test1)

## Install on Android

1. Download the APK to internal storage. These are single-file builds, so there is nothing to unzip.
2. Open the file from Downloads or your file manager. If Android asks, allow that app to install unknown apps for this install. You can turn the permission back off afterward.
3. Install and open the game. For the current Impostor release, the icon is named **VS Impostor: V4 (Touch Fix)**. The Opening Video Fix updates Touch Fix 2 in place, so do not uninstall it first.
4. On first launch in Impostor, tap the **top choice** to keep flashing on or the **bottom choice** to disable it. During songs, the lower half is divided into four invisible lanes. The note style can be switched in **Options → Preferences → V-Slice Notes**.

If Android says “App not installed,” check that the download finished, the file ends in `.apk`, and the phone has enough free **internal** storage to install it. Use the release labeled **Compatibility** if another QT Rewired install conflicts. Don't uninstall an old copy without backing up saves you want to keep.

## Verify or install from a computer

You do not need a computer for the steps above. For optional desktop testing, the scripts need Python 3 and Bash. The install script also needs [Android SDK Platform-Tools](https://developer.android.com/tools/releases/platform-tools) and an Android device that has approved USB debugging.

```sh
SHA=ad9a1f8999971c65c4c1ba4e1dfe1373958d6f20521c4638276c7e60a77a2e1e
python3 verify-apk.py VS-Impostor-V4-Android-Title-Handoff-arm64.apk --sha256 "$SHA"
bash install-apk.sh VS-Impostor-V4-Android-Title-Handoff-arm64.apk "$SHA"
```

For a release that does not have a built-in key, copy the SHA-256 next to its GitHub asset and pass it with `--sha256` to the verifier. The install helper also accepts the exact digest in place of the build key. These checks verify the downloaded bytes, not device performance.

## Source patches

The files here are patches, not a full checkout or a replacement for the original game assets. They target the original [Impostor V4 source](https://github.com/Clowfoe/IMPOSTOR-UPDATE) at commit `56e5fed954e8b3688529338422484c7a6896fd0c`.

- [Android source patch](impostor-v4-android.patch): native ARM64 configuration, touch input, optional V-Slice notes and Android media adapters.
- [Warning touch patch](impostor-v4-warning-touch.patch): two touch choices, a smooth highlight, and release-to-confirm without changing desktop controls.
- [Patch helper](apply-v4-patches.sh): checks the upstream commit and applies both patches to a clean source checkout.

```sh
bash apply-v4-patches.sh /path/to/clean-impostor-v4-checkout
```

For the current release, the [opening-video source ZIP](https://github.com/Zeptoreal1/Android-Game-Ports/releases/download/impostor-v4-android-video-fix4/Impostor-V4-Android-Opening-Video-Source.zip) adds the Android player bridge and larger warning choice. Apply its patch after the two base patches.

See `ANDROID-PATCH.md` in the patched source for the dependencies. Building the complete APK also requires the original assets, the Android SDK and NDK, Haxe/Lime/hxcpp, and a signing key. No signing keys are stored in this repository. Release notes distinguish signed builds, simulated tests, and physical-device testing.

## Credits

- **VS Impostor V4:** [the original Impostor team and contributors](https://github.com/Clowfoe/IMPOSTOR-UPDATE).
- **QT Rewired:** [RewiredCrew](https://github.com/RewiredCrew/QT-Rewired).
- **Friday Night Funkin' and V-Slice:** [The Funkin' Crew](https://github.com/FunkinCrew/Funkin) and the original artists, musicians and contributors.

Original code and assets remain under their respective upstream terms. Keep these private test builds private.
