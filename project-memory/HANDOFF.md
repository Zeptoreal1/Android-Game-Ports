# Android ports handoff

## Active project

- **Original VS Impostor V4 Android**, distinct from Legacy and QT Rewired. Original source: [Clowfoe/IMPOSTOR-UPDATE](https://github.com/Clowfoe/IMPOSTOR-UPDATE), pinned at `56e5fed954e8b3688529338422484c7a6896fd0c`.
- **Work branch:** `impostor-v4-menu-repair`. Keep its tests and compiled APK tied to the same commit; see [CI.json](CI.json) for the current link.
- **Product rules:** Keep original UI, screens, art, audio, charts and cutscenes. Android uses invisible gameplay lanes rather than visible note buttons. Clearly label emulator evidence; do not infer a physical-device pass.
- **Delivery:** Private GitHub Releases for direct APKs when ready. Actions artifacts are ZIPs containing a candidate APK and checksum. Do not market an unverified candidate as playable.

## Last verified behavior

[Android test run 47703819538](https://github.com/Zeptoreal1/Android-Game-Ports/actions/runs/47703819538) reached the main menu with both Red and Green. Story exited after building its difficulty UI. Freeplay rendered no verified frame; Android rejected the rimlight shader, and the real screenshot was the launcher despite a misleading job success. The follow-up build reads original weeks/charts from APK assets and fixes the shader’s float literal; the results are not inferred from the source change.

[Android test run 47707020668](https://github.com/Zeptoreal1/Android-Game-Ports/actions/runs/47707020668) visibly reached Story Week 1 and Freeplay, and physical phone feedback also confirms those menus open. Story loaded the original Sussus Moogus chart and began loading the Polus stage, then hit an SDL-thread null-pointer crash before song start. No song, Voting Time, or hitbox screenshot has yet been verified. The next candidate adds stage/Lua phase traces and repairs Android file and graphic loading without removing original content.

## Current signed candidate

[Run 47711690788](https://github.com/Zeptoreal1/Android-Game-Ports/actions/runs/47711690788) compiled signed ARM64 candidate `clean11` from commit `d11f8a9337480c38eebb70ea4548e06b23de019a`. APK SHA-256: `8b8ef6a15f836b3c06eacb5023e12629bb23f2cdfc8d83328c9658e0db007ee1`. The emulator verified the Freeplay menu. Story loaded the original stage metadata and Polus textures, then hit an SDL-thread segmentation fault during the first Lua script's startup, before song start. This candidate should not be distributed. [Run 47717828633](https://github.com/Zeptoreal1/Android-Game-Ports/actions/runs/47717828633) rebuilds the Android LuaJIT interpreter with matching headers and separates original Lua script compilation from execution in its logs. Gameplay is unverified.

[Run 47717828633](https://github.com/Zeptoreal1/Android-Game-Ports/actions/runs/47717828633) confirmed the native crash is during Lua compilation, before execution, even with LuaJIT rebuilt without JIT code generation. [Run 47721064349](https://github.com/Zeptoreal1/Android-Game-Ports/actions/runs/47721064349) tests a portable Lua 5.1 VM and validates original scripts without modifying their bytes. That build passed compilation and execution of the original Polus Lua script on Android. Story then exited on a separate lookup error: Lime treated the original Sussus Moogus `Voices.ogg` as a missing generic SOUND asset. Commit `34d3dcc61ecba04346ab5fad1e2f6a5a8d02f946` resolves the original song files directly, verifies APK audio integrity, and preserves event charts. A swipe starting off the ship advanced Story to Week 1 in the emulator; gameplay remains unverified.

[Run 47724382136](https://github.com/Zeptoreal1/Android-Game-Ports/actions/runs/47724382136) verified that both original Ogg stems for Sussus Moogus and Voting Time are in the signed APK. The Story test still exited because the resolver called a throwing Lime manifest lookup before reaching Android's file fallback. Commit `1c5ce063d92e30d60f867e5224f476cf27750420` reverses that order and uses Android's asset bridge directly for song stems. The first gameplay frame is not yet verified.

[Run 47730940243](https://github.com/Zeptoreal1/Android-Game-Ports/actions/runs/47730940243) decoded both original Sussus Moogus Ogg stems and loaded the original chart, events, and HUD. Story then reached its opening dialogue, where the engine requested a hyphenated filename and failed to find the original space-named dialogue Ogg. Commit `b4ca2e736b9e479930249996d28e73b5932a7eba` adds exact-path audio resolution and the original naming fallback, allows touch to advance dialogue, and extends CI through dialogue toward playable notes. No verified gameplay screenshot yet.

[Run 47737433085](https://github.com/Zeptoreal1/Android-Game-Ports/actions/runs/47737433085) decoded the original dialogue audio and visibly rendered Red's opening dialogue on the Polus stage in the Android emulator. No crash was recorded at that point; the test timed out waiting for the original `DialogueBox.hx` to accept input. [Run 47744407293](https://github.com/Zeptoreal1/Android-Game-Ports/actions/runs/47744407293) adds touch to that screen and tests through it. A real Story intro screenshot was captured; notes and gameplay are still unverified.

[Run 47744407293](https://github.com/Zeptoreal1/Android-Game-Ports/actions/runs/47744407293) passed build, Freeplay menu, and Story. Taps completed the original dialogue and Sussus Moogus started; the original note lanes and stage are visible in two emulator screenshots. Signed APK SHA-256 `b6c575dffd47d9445a24eecc368a556f2351bbc2832feb8a47bb6cc1d82a6fec`; the [candidate artifact](https://github.com/Zeptoreal1/Android-Game-Ports/actions/runs/47744407293/artifacts/16028332904) is a ZIP containing that APK. Both the raw gameplay screenshot and a separate invisible-hitbox guide were delivered. No physical phone, Voting Time, or all-level pass is claimed. An isolated QA workflow on branch `impostor-v4-clean17-qa` tests both remaining menus and Voting Time against that exact APK, without a rebuild or production progression changes.

[Extended QA run 47751520981](https://github.com/Zeptoreal1/Android-Game-Ports/actions/runs/47751520981) captured the original Settings X, but its tap did not produce a return marker. The Voting check reached Freeplay but stopped on a back tap before it reached the Voting fixture. [Retry 47754552868](https://github.com/Zeptoreal1/Android-Game-Ports/actions/runs/47754552868) tests the same signed APK and records X, Android Back and Credits separately. Voting no longer depends on the Freeplay back tap.

[Run 47754552868](https://github.com/Zeptoreal1/Android-Game-Ports/actions/runs/47754552868) verified Settings X returns to the main menu, and Freeplay launched Magmatic on the exact APK. Credits and its original X rendered, but swipe and X did not respond in that check; Android system Back returned to the launcher instead. Voting was not reached: the second horizontal swipe did not reach section 2. [Run 47758292613](https://github.com/Zeptoreal1/Android-Game-Ports/actions/runs/47758292613) gates progression on the section transition trace and probes Credits swipe directions separately.

## Next decisions

1. Verify that Story Mode and Freeplay stay on screen and start a song. Capture real screenshots for both screens, the first level, Voting Time, and the invisible lanes annotated on a gameplay screenshot. Report unavailable screenshots honestly.
2. Verify the new original-X controls in Credits and Settings, Android Back in gameplay, and Story ship swipes away from the ship. Latest request: skip the blocking flashing warning and leave flashing off for a fresh install; cap gameplay at 90 FPS with VSync.
3. Add verified buildable source under `Impostor V4 Source/` only after the full port is ready. Keep original credits and upstream asset terms.

## Keeping this accurate

Codex reads this file and CI.json at the start of repository work. The scheduled Codex refresh updates [CI.json](CI.json) when job status changes. The GitHub workflow keeps [RECENT-CI.json](RECENT-CI.json), a bounded timeline of the last eight runs. Neither copies raw logs or chat history. This handoff gets edited only for a meaningful verified project decision, with a run or commit link where possible. No personal information, secrets, raw logs, or chat history belong here.
