# Android Game Ports

![Android Game Ports: private build and download hub](docs/port-hub.svg)

Unofficial Android ports, signed test APKs, and honest notes on what actually runs. This repository is private. Sign into the GitHub account with access before opening downloads.

[**Current Impostor V4 test**](https://github.com/Zeptoreal1/Android-Game-Ports/actions/runs/47707020668) · [**GitHub Releases**](https://github.com/Zeptoreal1/Android-Game-Ports/releases) · [**Phone install help**](docs/install.md) · [**Build and test guide**](docs/build-and-test.md) · [**Project handoff**](project-memory/HANDOFF.md)

## New: Codename Engine (Friday Night Funkin')

An arm64 Android build of [Codename Engine](https://github.com/CodenameCrew/CodenameEngine), built from the engine developers' own mobile branch: visible touch hitboxes in songs, touch gestures in menus, and V-Slice arrows. The first test APK crashed on open; the rebuilt APK **hasn't been run on a phone or emulator yet**. See [codename-engine/README.md](codename-engine/README.md) for the changes, how to build it and what's verified.

## Current project: VS Impostor V4

This port is based on the original 2023 **VS Impostor V4**, not Impostor Legacy or a different mod. It uses the original game’s screens, fonts, animations, music, charts, and cutscenes. Android-specific work focuses on touch input, audio and video playback, and making the original assets load reliably.

| What you want | Where to look |
| :--- | :--- |
| See the current crash-fix build | [GitHub Actions run](https://github.com/Zeptoreal1/Android-Game-Ports/actions/runs/47707020668). If it is still building, there won’t be a download yet. |
| Install a one-file APK | [GitHub Releases](https://github.com/Zeptoreal1/Android-Game-Ports/releases). Pick the named `.apk` under **Assets**, not either **Source code** archive. Check the release notes for known crashes first. |
| Try a build before it reaches Releases | Open a successful Actions run and get **impostor-v4-clean-arm64-candidate** under **Artifacts**. Extract the single APK from the ZIP. |
| See what’s actually fixed | Look at the verification table below and the matching run’s emulator results. A successful compile does not mean a playable port. |

> [!IMPORTANT]
> **No gameplay-verified release has been published yet.** The older test APK can open the main menu, but Story and Freeplay both failed in testing. The current rebuild targets those crashes. Don’t reinstall an older test expecting a fix.

### Latest verified baseline

| Check | Result |
| :--- | :--- |
| Installs on a Samsung Galaxy A07 4G | An earlier test APK installed, but the phone reproduced both menu failures. |
| Original title and main menu | Confirmed on the Android emulator. Red is back in the main menu. |
| Story Mode | The old test crashed after building its difficulty UI. The replacement reads the original week and chart files directly from the APK. |
| Freeplay | The old test closed when Android rejected its portrait shader. The replacement fixes the shader without removing the lighting effect. |
| First level, Voting Time, and mobile hitboxes | Not verified in gameplay yet. Gameplay screenshots will be labeled separately from main-menu and emulator setup screenshots. |

### What’s next

- Verify Story and Freeplay open, stay on screen, and launch an actual song.
- Capture Story, Freeplay, the first song, Voting Time, and a gameplay screenshot with the invisible touch zones marked on the **image only**.
- Improve navigation without redesigning menus: reuse the game’s X, support Android Back, and make Credits swipe without opening links accidentally.
- Once the full port is ready, add the buildable Android source under **`Impostor V4 Source/`** along with setup, build, and asset instructions. For now, the repository has build scripts and patch files, not a complete source checkout.

## Credits

- [VS Impostor V4](https://github.com/Clowfoe/IMPOSTOR-UPDATE) by the original Impostor team, artists, musicians, and contributors.
- [Friday Night Funkin’ and V-Slice](https://github.com/FunkinCrew/Funkin) by The Funkin’ Crew and contributors.

These are unofficial private builds. Keep the APKs within their intended audience and follow each upstream project’s code and asset terms.
