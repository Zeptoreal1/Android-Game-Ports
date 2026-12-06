# Android ports handoff

## Active project

- **Original VS Impostor V4 Android**, distinct from Legacy and QT Rewired. Original source: [Clowfoe/IMPOSTOR-UPDATE](https://github.com/Clowfoe/IMPOSTOR-UPDATE), pinned at `56e5fed954e8b3688529338422484c7a6896fd0c`.
- **Work branch:** `impostor-v4-menu-repair`. Keep its tests and compiled APK tied to the same commit; see [CI.json](CI.json) for the current link.
- **Product rules:** Keep original UI, screens, art, audio, charts and cutscenes. Android uses invisible gameplay lanes rather than visible note buttons. Clearly label emulator evidence; do not infer a physical-device pass.
- **Delivery:** Private GitHub Releases for direct APKs when ready. Actions artifacts are ZIPs containing a candidate APK and checksum. Do not market an unverified candidate as playable.

## Last verified behavior

[Android test run 47703819538](https://github.com/Zeptoreal1/Android-Game-Ports/actions/runs/47703819538) reached the main menu with both Red and Green. Story exited after building its difficulty UI. Freeplay rendered no verified frame; Android rejected the rimlight shader, and the real screenshot was the launcher despite a misleading job success. The follow-up build reads original weeks/charts from APK assets and fixes the shader’s float literal; the results are not inferred from the source change.

## Next decisions

1. Verify that Story Mode and Freeplay stay on screen and start a song. Capture real screenshots for both screens, the first level, Voting Time, and the invisible lanes annotated on a gameplay screenshot. Report unavailable screenshots honestly.
2. After the crash-fix APK, add missing Back controls using the original X art. Android Back should exit menus or pause gameplay, and Credits needs a swipe that does not open links accidentally. Keep flashing-warning changes out of the current crash-only build.
3. Add verified buildable source under `Impostor V4 Source/` only after the full port is ready. Keep original credits and upstream asset terms.

## Keeping this accurate

Codex reads this file and CI.json at the start of repository work. The scheduled Codex refresh updates [CI.json](CI.json) when job status changes. The GitHub workflow keeps [RECENT-CI.json](RECENT-CI.json), a bounded timeline of the last eight runs. Neither copies raw logs or chat history. This handoff gets edited only for a meaningful verified project decision, with a run or commit link where possible. No personal information, secrets, raw logs, or chat history belong here.
