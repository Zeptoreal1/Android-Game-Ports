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

[Run 47758292613](https://github.com/Zeptoreal1/Android-Game-Ports/actions/runs/47758292613) reached rendered Voting Time gameplay with the signed clean17 APK and a disposable test save. Credits swipes worked in both directions but its X did not leave the screen. [Clean18 commit](https://github.com/Zeptoreal1/Android-Game-Ports/commit/7098f296157c300bc3b6f03709901e85404c3d95) fixes the coordinate mismatch between the unzoomed X and the zoomed Credits camera, then rechecks Story, Freeplay and Credits.

### Current signed candidate: Clean18

[Run 47762113191](https://github.com/Zeptoreal1/Android-Game-Ports/actions/runs/47762113191), commit `7098f296157c300bc3b6f03709901e85404c3d95`, built and signed ARM64 package `io.vsimpostor.v4.clean18`. All three emulator checks passed: Credits swipe and X return to main (screens verified), Freeplay menu, and Story Sussus Moogus song start with original UI and stage. This does not certify every song, sustained 90 FPS or a Samsung device. Voting Time gameplay was independently verified on clean17 above, not repeated on clean18. [Private Actions ZIP](https://github.com/Zeptoreal1/Android-Game-Ports/actions/runs/47762113191/artifacts/16034969411) (1,901,516,366 bytes, expires 2026-12-10 06:40 UTC) contains the signed APK and SHA256.txt; ZIP SHA-256 `30e59d14574a7928db4a4b9936d232f6bfb86dc0c85d763c411fe3ee54cd7975`. Candidate link and actual screenshots were delivered. It installs alongside clean17; no GitHub Release was published.

### Separate signed level-test candidate: Clean19

[Build and smoke run 47781087834](https://github.com/Zeptoreal1/Android-Game-Ports/actions/runs/47781087834) at `1a4d4c4efce4b8d3022db8d05eaa5d1e64c743e1` produced ARM64 package `io.vsimpostor.v4.clean19`, separate from Clean18. The [private candidate ZIP](https://github.com/Zeptoreal1/Android-Game-Ports/actions/runs/47781087834/artifacts/16044306489) contains the signed APK and checksum. Emulator checks verified all 55 Freeplay cards available, 13 Story entries, a Story Sussus Moogus start, and input in the upper half of a full-height lane. This is an unlock-and-touch test build, not an all-level stability pass.

[Freeplay QA 47785888370](https://github.com/Zeptoreal1/Android-Game-Ports/actions/runs/47785888370) and [retry 47791664888](https://github.com/Zeptoreal1/Android-Game-Ports/actions/runs/47791664888) captured actual gameplay on Clean19 for Who, Top 10, Voting Time, Torture and Sussus Moogus. Boiling Point exited during startup after a fragment-shader overload error on the Android emulator. [Special tracks QA 47794415726](https://github.com/Zeptoreal1/Android-Game-Ports/actions/runs/47794415726) captured Finale, Identity Crisis, Sauces Moogus, ROOMCODE and Tomongus Tuesday. [Requested tracks QA 47794842116](https://github.com/Zeptoreal1/Android-Game-Ports/actions/runs/47794842116) visually verified Danger and Double Kill; O2 did not reach gameplay: the Android chart loader looked up lowercase `assets/data/o2/o2-hard.json`, while the pinned source stores `assets/preload/data/O2/O2-hard.json`. The original O2 audio and events also use uppercase directory names; no candidate changes were made. These are emulator gameplay starts, not complete clears or physical phone tests. No changes to the signed APK were made for screenshots.

## Separate project: Chat Fusion (Android)

`chat-fusion-android/` on branch `claude/loving-maxwell-n2onz4` is one Android app that merges [Chat On Steroids](https://github.com/totec448-spec/chat-on-steroids) and [Codex ChatGPT Web](https://github.com/miuuyy/codex-chatgpt-web), both MIT. It uses the ChatGPT web session in WebViews, a merged mobile UI, and an on-device `fusion-tool` text protocol instead of the desktop MCP tunnel. `build-apk.sh` builds with SDK tools only, because Maven Central returned 429 to Gradle in the cloud container. A Chromium run at phone size passed the full harness loop (plan, write approval, command, step for you, finish) against a scripted stand-in for ChatGPT. Nothing has been verified on a device or emulator. [Run 50108623244](https://github.com/Zeptoreal1/Android-Game-Ports/actions/runs/50108623244) never started: GitHub blocked the job over account billing or the spending limit.
Version 2 (same branch) switched the UI to the Chat On Steroids design and added phone control through an accessibility service (screen tree, screenshots sent to ChatGPT, taps, typing, opening apps). It added a passkey shim: WebAuthn can't work in a third-party WebView, so the shim shows a message instead. Renderer-crash recovery, a 4-page cap with idle page reaping, and batched rendering target the reported crashes and lag; the root cause of those crashes is inferred, not confirmed on a device. Sign-in also gained cookie import from a desktop session. The phone flow and the harness flow passed in Chromium with mocked native calls. The device is still unverified.
Checked against live chatgpt.com (logged out, phone viewport, 2026-12-17): the mobile web composer is `textarea#mobile-composer-prompt`, Send is `button[aria-label="Send message"]`, and replies are `li[data-message-role="assistant"]` with `data-message-complete` inside `ol[data-conversation-transcript]`. The page driver now matches these. Logged-out chatting was later blocked with "Sign in to continue", so the signed-in model picker remains unverified.

## Next decisions

1. Verify that Story Mode and Freeplay stay on screen and start a song. Capture real screenshots for both screens, the first level, Voting Time, and the invisible lanes annotated on a gameplay screenshot. Report unavailable screenshots honestly.
2. Verify the new original-X controls in Credits and Settings, Android Back in gameplay, and Story ship swipes away from the ship. Latest request: skip the blocking flashing warning and leave flashing off for a fresh install; cap gameplay at 90 FPS with VSync.
3. Add verified buildable source under `Impostor V4 Source/` only after the full port is ready. Keep original credits and upstream asset terms.

## Keeping this accurate

Codex reads this file and CI.json at the start of repository work. The scheduled Codex refresh updates [CI.json](CI.json) when job status changes. The GitHub workflow keeps [RECENT-CI.json](RECENT-CI.json), a bounded timeline of the last eight runs. Neither copies raw logs or chat history. This handoff gets edited only for a meaningful verified project decision, with a run or commit link where possible. No personal information, secrets, raw logs, or chat history belong here.

## Chat Fusion v3.5 (verified facts)
- **New code:**
  - `assets/app/tools.js`: tool builder, themes, phone files, check-ins and the MCP bridge. It loads after app.js and shares globals with it. Watch for global name clashes: `filesSheet` already existed and the new sheet was renamed to `phoneFilesSheet`.
  - `McpServer.java` and `KeepAliveService.java`.
- **Sandbox (tested in Chromium on a file:// page with the app CSP):** blob workers run with `worker-src blob:`. Inside them fetch and eval are blocked and FusionNative is undefined.
- **MCP server (tested on a desktop JVM with a stubbed MainActivity):** without the token it returns 401, with an Origin header 403, and initialize, tools/list, tools/call and unknown methods work (unknown gives -32601). Not run on a device.
- **Not verified on a real device:** gestures (drag via continueStroke), MANAGE_EXTERNAL_STORAGE flow, foreground service on Android 14+.

## Chat Fusion v3.6 (verified facts)
- **Shizuku:** client jars 13.1.5 are vendored in `chat-fusion-android/app/libs`. `build-apk.sh` puts them through javac and d8; 30 `rikka/shizuku` classes ended up in classes.dex. Not run on a device.
- **MCP path-token auth, tested on a desktop JVM:**
  - Requests with an `Origin: https://chatgpt.com` header get 200.
  - Wrong tokens get 401, plus the instance header.
  - The 20th wrong token in a minute gets 429.
- **cloudflared 2026.12.2:** its quick tunnel printed a `*.trycloudflare.com` URL that the app's grep extracts. The edge connection failed in the build sandbox (DNS for argotunnel blocked), so the public route has NOT been tested end to end.
- **Send recovery, tested against a mock page** (late composer, Send ignores 6 presses): recovered with exactly 1 user message, and the second resend was skipped.

## Chat Fusion v3.6.1 (verified facts)
- **User's ChatGPT model picker** (from their screenshot): the top level is "6.2 Sol High" (an effort row), Default, GPT-6.3 Astra, GPT-6.2 Sol, GPT-6.1 Terra, GPT-6 Luna, and "Older models" ▸ (Back, GPT-6.2 Astra, GPT-6.2 Sol Work). There is no top-level "Instant".
  - pickModel now opens the effort rows and submenus in turn. When Instant was asked for and isn't there, it takes the fastest effort (Instant/None/Minimal/Light/Low).
  - Tested against a mock of that menu. The real effort list is still unknown.
- **exec:**
  - stdin is now closed.
  - A wrapper writes the command's PID so Stop and timeouts kill the whole process tree. Tested on Linux sh: nothing is left running and nothing runs after the kill.
  - Cause of the user's stall: `sh largest-files.sh` stayed running until the 120 s timeout.

## Chat Fusion v3.6.2 (verified facts)
- **User report:** Instant only shows in their ChatGPT picker once usage is exhausted.
  - The default model is now `current`. A migration (`setup.currentDefault`) moves `instant` settings and chats to `current`, except chats switched by a limit.
  - Chats switched by a limit carry `chat.limitSwitched`. When such a chat reopens, the picker looks for a real Instant row only (`noFast`). If none is found, the chat reverts to `current` with a note. Tested against the mock picker only.
- **Theme engine** (tools.js): seed-based palettes for both modes, contrast checks, text and bubble styles, canvas particles, and Undo.
  - Fixed bugs, reproduced in the preview: a partial palette (purple page with grey cards), light mode with dark text, and low-contrast ink being accepted.
  - Tested in the desktop preview only, not on a device.

## Chat Fusion v3.6.3 (verified facts)
- **Bug, from the user's device:** every Shizuku action failed with "IllegalArgumentException: process hasn't exited".
  - Cause: `Process.waitFor(timeout)` polls `exitValue()`. Shizuku's remote process sends the "not exited" error over binder as an IllegalArgumentException, which the poll doesn't catch.
  - Fix: `ShizukuBridge.exec` now calls a plain `waitFor()` on a worker thread and bounds it with `join(timeout)`.
  - Tested with a fake desktop Process that throws the same error. Not yet confirmed on the device.

## Chat Fusion v3.6.4 (verified facts)
- **User report:** pressing the Termux row after installing Termux did nothing.
  - Cause: requestPermissions for `com.termux.permission.RUN_COMMAND` can return without showing a dialog. This happens when the permission isn't defined (old Play Store Termux) or when the request is refused automatically.
- **Changes:**
  - `termuxPermission` now returns JSON. It reports when the permission is undefined.
  - A denied result (request code 14) opens App info, with a toast pointing to Additional permissions.
  - A new Termux sheet covers install, allow-external-apps (Copy and open Termux) and Allow.
  - When Shizuku is connected, Allow uses `pm grant`. "Grant everything with Shizuku" includes it too.
- **Tested:** the preview flows only (tx.js, tx2.js). Not tested on a device.

## Chat Fusion v3.6.5 (verified facts)
- **User report:** "Sent, but the app could not read ChatGPT's reply after 45 s" with the "6.2 Sol High" thinking model. The user asked for no limits.
- **Changes:**
  - The 45 s failure is replaced by a one-time "still waiting" note.
  - Recovery no longer gives up. It re-reads every 75 s, reloads at attempts 2, 6, 10 and so on, and only Stop ends the wait.
  - Tool rounds now default to 0, meaning no limit. A one-time migration (`setup.unlimitedRounds`) applies this to existing installs.
  - The driver's `busy()` also counts a newest turn that only shows "Thinking…/Reasoning…".
  - The preview mock has a `window.__slowReplyMs` hook.
- Tested in the preview: a reply delayed 95 s was read and the task continued; before this change it failed at 45 s. Not tested on a device.
- v3.6.6: a possible endless wait after v3.6.5 is fixed (not reproduced on a device). busy() now only counts a bare thinking line under 60 chars with no markdown root, and a reply with no text change for 45 s ends the turn even if busy stays on.

## Chat Fusion v3.7 (verified facts)
- **User report:** in the Tool Manager, "Validate" (and every other button) showed only "Failed".
  - Cause: `act()` rendered the result, then `.then(() => toolDetail(name))` re-rendered the sheet and wiped it. Validate results carry `errors[]` but no `error`, so the toast said "Failed".
  - Fix: the last result per tool is kept (`ui.tbLast`) and shown as a readable card (`tbResultView`) with every error and warning. Toasts give the first reason (`tbWhy`). Test arguments are pre-filled from the input schema.
  - The sandbox falls back to a data: URL worker if the blob Worker can't be constructed. This was never confirmed as the cause on the device.
- **Rendering bug:** `stripToolText` removed tool JSON but left an empty ``` fence, which showed as empty "text" code boxes. It now removes whole fenced tool blocks first.
- **UI:** a Material 3 layer, `assets/app/m3.css`, loaded after app.css. It covers shapes, type, top app bar, bottom sheets with a handle, M3 switch, segmented buttons, outlined fields, menus, navigation drawer, snackbar, a touch ripple (app.js `m3Touch`) and motion.
  - Colours still come from the theme tokens, so themes and theme_set are unchanged.
- **Tested:** the preview only (shoot2 errors [], tm.js, tb.js, tcf.js). Not tested on a device.

## Chat Fusion 4.0 Flutter, stage 1 (verified facts)
- **User request:** "use the actual material 3 expressive use flutter". The user chose Flutter over Compose and over upgrading the web-view app.
- **Project:** `chat-fusion-flutter/`, Flutter 3.50.3, Dart 3.14, `material_ui` 1.14.0. Package `io.chatfusion.flutter`, installs beside the web-view app.
- **What `material_ui` provides:** `StyleVariant.material3Expressive` for icon, filled, text, outlined and elevated buttons and FABs; `LoadingIndicator(.contained)`; `MaterialShapes`; `MaterialShapeBorder`, which morphs when lerped.
  - Not provided (built in `lib/ui/expressive.dart`): button groups, a morphing send button, spring curves.
- **Engine port:** page driver unchanged, plus prompt, parse, send-and-wait and core tools. Phone control, Shizuku, MCP, tool builder, voice and projects are NOT ported yet.
- **Gradle:** Maven Central returns 429 in the sandbox. Builds used a session-only `~/.gradle/init.d/mirror.gradle` that redirects Maven Central to maven-central.storage-download.googleapis.com. Nothing about this is in the repo.
- **Tested:** `flutter analyze` (style notes only), engine unit tests (5 passing), and screen goldens rendered in `flutter test` (test/screens/out).
  - The APK builds (arm64, 18.3 MB).
  - Not run on a device; the WebView and ChatGPT parts are untested.

## Chat Fusion 4.1 Flutter (verified facts)
- **Scope:**
  - All web-view features ported to `chat-fusion-flutter`.
  - Execution modes: normal, always, steer, parallel, plan.
  - UI revamp with a pill nav bar and the `tonalSpot` scheme.
  - Promo image (4.1) was replaced by `docs/flutter/promo-4.2.png` in 4.2.
- **Native bridge:** Dart calls `NativeBridge` methods by name over the MethodChannel `chatfusion/native`. Async replies come back as `reply`, events as `event`. Proguard keeps `io.chatfusion.flutter.**` and the Shizuku classes.
- **Engine extensions:** the `ToolBuilder` extension was renamed from `Builder`, which clashed with Flutter's `Builder` widget.
- **Secrets:** the MCP and Telegram tokens go through `Secrets.java` (AES-GCM with the AndroidKeyStore key `chatfusion-secrets`); old plaintext preferences are migrated on first read.
- **Tested here:**
  - `flutter analyze`: no errors or warnings.
  - 7 engine tests pass.
  - Screen goldens render (`test/screens/out`, copied to `docs/flutter`).
  - The release APK builds (arm64, 19.0 MB, versionName 4.1.0); the manifest has the accessibility, keep-alive and Shizuku entries.
  - The sandbox JS harness was checked in Node.
- **Unresolved / unverified:** nothing has run on a device yet:
  - The WebView page driver.
  - MCP via a real ChatGPT connector.
  - The cloudflared tunnel.
  - Keystore.
  - The headless sandbox WebView.
  - Screenshot benchmark numbers (the user must run them on the Phone page).


## Chat Fusion 4.2 Flutter (verified facts)
- **Reply detection:** `chatgpt-page.js` `status()` now returns `fresh` (the last assistant turn follows the newest user turn and differs from the reply seen before sending, by id or text) and `thinking` (visible reasoning text). Counting messages was wrong because long chats unmount old turns; that caused repeated old replies and endless "Thinking". Checked with jsdom only.
- **Code in replies:** CodeMirror code boxes (`.cm-editor` / `.cm-line`) are read and put back in fences; an unclosed tool-call JSON is hidden while it streams. Covered by engine tests.
- **New in the UI:** step timeline (`lib/ui/steps.dart`), green/red diffs (`lib/engine/diff.dart`, Myers), a changes card after each turn, `fusion-ui` JSON blocks rendered as app UI (`lib/ui/genui.dart`), a model sheet, a mode sheet with "Work for" (timed Always-On, 15 min to 24 h), a round pause button, the "Chat ???" header (the card text is a placeholder until the user says what it should say).
- **GitHub (`lib/engine/github.dart`):** fine-grained token kept via `Secrets`; import via the contents API (1 MB/file, 1500 files, 40 MB); PR via blobs → tree → commit → ref `chat-fusion/<ts>` → pull. The `github_pr` tool always asks for approval. **Not tested against the real GitHub API.**
- **Tested here:** `flutter analyze` with no errors or warnings, 12 engine/diff tests, 13 screen goldens (`docs/flutter`), release APK arm64 versionName 4.2.0 (code 102).
- **Unverified:** device runs, real ChatGPT, GitHub calls, timed runs over hours, WebView file previews in `fusion-ui` web blocks.

## Chat Fusion 4.2.1 Flutter (verified facts)
- **Accessibility label clash:** the web-view app and the Flutter app both labelled their accessibility service "Chat Fusion phone control", so enabling the old one leaves the Flutter app with phone control off. The Flutter one is now "Chat Fusion 4 phone control". This is the likely cause of a reported screenshot failure; the user's actual error text was not seen.
- **Shizuku screenshot fallback:** `NativeBridge.shizukuScreenshot` runs `screencap -p` through Shizuku and saves `shots/<id>.jpg` like the accessibility path. Compiled only; not run on a device.
- **Fonts:** Inter 4.1 (converted from the `inter-ui` npm woff2 files with fontTools) and JetBrains Mono, both OFL, bundled with licence files.
- **Naming:** mode id `always` is unchanged in stored data; only its label is now "Persistent".

## Chat Fusion 4.3.0 Flutter (verified facts)
- **Space tab** (`lib/ui/space.dart`, shell index 2): browses `workspace/projects/<id>`; file preview; "Change with ChatGPT" starts a new chat in that project; save to Downloads via `NativeBridge.saveToDownloads` (MediaStore on Android 10+, refuses paths outside the workspace). Download path compiled only, not run on a device.
- **Background running:** `chatgpt-page.js` overrides `document.visibilityState`/`hidden`/`hasFocus`, swallows visibilitychange/blur and adds a rAF timeout fallback; every run starts KeepAliveService. jsdom check only; not confirmed on a device that WebView keeps streaming while backgrounded.
- **Overlay pill** (`PhoneControlService.buildBar`) and auto-return (`openSelf()` from the accessibility service, `settings.returnToApp`) are compiled only; the native overlay can't be rendered in tests.
- **Header:** "Chat" title and `MysteryPill` removed; its sweep-gradient edge is now `GlowEdge` around the model chip.
- **Tested here:** `flutter analyze` with no errors or warnings, 13 engine/diff tests, 15 screen goldens (`docs/flutter`), release APK arm64 versionName 4.3.0 (code 104).

## Chat Fusion 4.4.0 Flutter (verified facts)
- **Keyboard gap bug:** the shell's Scaffold removes the keyboard inset from MediaQuery, so `_Composer` saw 0 and kept its 88 px nav-bar padding above the keyboard. It now reads `View.of(context).viewInsets`. `test/composer_test.dart` checks the field ends within 24 px of the keyboard.
- **Writing blocks** (`lib/ui/writing.dart`): versions are stored per chat in `Chat.writings[title]` (by `agent` or `you`); ChatGPT's version is added once its block is closed. Share uses the new `NativeBridge.shareText` (ACTION_SEND chooser), compiled only.
- **Space** tree and file editor (`lib/ui/space.dart`): edits are written to the workspace file 600 ms after typing stops.
- **Tested here:** `flutter analyze` with no errors or warnings, 14 tests, 18 screen goldens, release APK arm64 versionName 4.4.0 (code 105). Not run on a device.


## Chat Fusion 4.5.0 Flutter (verified facts)

- Branch `claude/loving-maxwell-n2onz4`; version 4.5.0+106; release arm64 APK builds (21.0 MB, test keystore). `aapt2 dump badging` lists RECORD_AUDIO and FOREGROUND_SERVICE_MICROPHONE.
- Live Assist native code: `android/app/src/main/java/io/chatfusion/flutter/live/`. Joyride (MIT) files are ported with headers; licence in `assets/licenses/joyride.txt`; Joyride's `cursor.png` is kept at the user's request.
- Decision: Joyride's ChatLogin / SkydiveSignaling / SkydivePeer / SkydiveVideo / JS runtime are not used. They use the Codex CLI OAuth client id and the undocumented `chatgpt.com/realtime/sd` as a macOS client. Live Assist runs on the chat's provider: the ChatGPT web page, or an OpenAI-compatible API or local model (Settings → AI provider).
- Unit tests: `cd android && ./gradlew :app:testDebugUnitTest` (AGP 9 has no release unit-test task). 26 pass. Dart: composer, engine, diff and live tests, 23 pass. Goldens: 22 screens.
- Not verified on a device: capture cadence, speech-recognition restarts, barge-in thresholds on real speakers, gesture timing, the foreground-service start from the accessibility service, battery. `TYPE_TOUCH_INTERACTION_START` may only fire with touch exploration on; user priority also uses click, long-click and text-change events that no Live action caused.
- Known limitations: MCP transport does not list the live_* tools (fusion-tool blocks do). The API provider has no tool-call API integration; it uses the same fenced blocks. The API path was tested only through its SSE parser, not against a live server.

## Chat Fusion 4.6.0 Flutter (verified facts)

- Version 4.6.0+107; release arm64 APK builds (21.3 MB, test keystore). Fixes from the 136-finding source audit of 4.4.0: atomic queued Store saves with `.bak` and corrupt-file recovery, turn deadlines and cancellation, `update_plan`/fusion-tool schema parsing (`schemaFromLine`), bounded Myers diff, attachment/picker/TTS/listen error paths, Downloads export via MediaStore IS_PENDING (API < 29: WRITE_EXTERNAL_STORAGE, maxSdk 28).
- Screenshot failures: `PhoneControlService` ran view changes and gestures on a worker thread; all view/gesture work now posts to the main thread. Not confirmed on a device.
- Phone cursor: `TapCursor.java` is one persistent untouchable overlay that glides to each tap (Joyride cursor art). Live mode now hides only the ink during capture, not the pointer.
- Phone pill: rebuilt as an M3 Expressive pill with live text (`phoneBarLive`, throttled 500 ms) and an animated expand/collapse.
- Raw `fusion-ui {json}` in replies: `markdown.dart` turns an unfenced label plus a balanced JSON object into a fusion-ui block.
- Thinking headline shows the ChatGPT page's live activity line (`thinkingText()` TreeWalker in `chatgpt-page.js`).
- App control (`lib/engine/app_control.dart`, `lib/ui/look.dart`): app_customize / app_mod / app_highlight / app_navigate / app_setting. Settings → Customise has a switch, Reset appearance and Remove all mods. Decision: mods are HTML/CSS/JS in a sandboxed WebView (no file access, https/about/data only); no runtime Java/Kotlin loading. Permission-type settings need the user's approval.
- Tests: `flutter analyze` clean; Dart 43 pass (composer, engine, diff, live, audit); Kotlin/JVM 30 pass; 27 screen goldens in `docs/flutter`.
- Not verified on a device: the native pill, TapCursor, the screenshot thread fix, TTS, pickers, Downloads export, mods in a WebView (goldens cannot render WebViews or native overlays).

## Chat Fusion 4.6.1 Flutter (verified facts)

- Version 4.6.1+108; release arm64 APK builds and passes apksigner verify (test keystore).
- app_customize `colors` maps friendly names (`colorAliases` in `app_control.dart`) to ColorScheme roles via `applyLookColors` (`look.dart`), with auto-contrast text. `pill`/`pill_accent` go to native `phoneBarColors` (strings, #AARRGGBB).
- Persistent "until done" (untimed, lead chat): session_finish is rejected while plan steps are open; first call gets a review pass (`_Run.finishReviewed`); then `verified` (list) is required. `alwaysBudget` now limits consecutive no-tool continuations (`_Run.idle`), not total ones. Timed sessions are unchanged.
- The user's "stops after ~10 min, session finished" report was not reproduced (no device or account here). The likely cause is the AI calling session_finish early, which this change targets. Not confirmed on a real run.
- File viewer text size `Settings.fileFont` (default 17, 12 to 30).
- Tests: Dart 46 pass, Kotlin/JVM tests pass, 29 goldens (new 10d-space-text, 19-colours).

## Chat Fusion 4.7.0 Flutter (verified facts)

- Version 4.7.0+109; release arm64 APK builds and passes apksigner verify (test keystore). Dart 48 tests and Kotlin/JVM 31 tests pass; 32 goldens.
- Reply reader (`assets/bridge/chatgpt-page.js`): `skipEl` drops sr-only/"ChatGPT said" headings and buttons; `holdsBlock` treats wrappers of code blocks and tables as blocks; `codeLang` looks up to 3 ancestors for a label; `tidyReply` merges a lone label line into the fence. Checked in headless Chromium against hand-made DOMs, not against live chatgpt.com. `Engine.stripTools` also removes such leftovers.
- Cursor: `TapCursor.travelMs` / `LivePointer.travelMs` (0 when already there, else 280–750 ms by distance). `LiveGesture` delays the click until the glide ends; held strokes (phase down/move/up) are not delayed. While Live runs, `PhoneControlService` gestures use `LiveSession.glide/press/follow`, and the phone pill defers to the Live pill.
- `phone_open_app` → `PhoneControlService.openAppVisibly`: HOME, find icon by text/description in non-own windows, `tapPx`, verify the foreground package after 1.2 s; otherwise swipe up to the app drawer and retry once; otherwise launch the intent. `phoneOpenAppDirect` keeps the old behaviour. `phone_tap {text}` → `clickTextVisibly`.
- Live pill: `live/LiveControls.kt` rewritten (caption(), expanding detail). `LiveSession.say` and final heard text also show as captions.
- Live rules: `Settings.liveRules` (defaults `defaultLiveRules`), appended to `liveText`.
- Not verified on a device: icon finding on real launchers (labels and descriptions vary by launcher; the drawer gesture is assumed to be a swipe up), glide timings, pill layout on narrow screens.

## Chat Fusion 4.8.0 Flutter (verified facts)

- Version 4.8.0+110; release arm64 APK (22.2 MB) builds and passes apksigner verify (test keystore). `flutter analyze` shows no errors; Dart 52 tests and Kotlin/JVM 31 tests pass; 35 goldens (new 20-bubbles, 20b-bubbles-default, 21-attach-menu).
- Media: `MediaAccess.java` (MediaStore list/thumb/copy; ids `image:N`/`video:N`; copies must stay inside the app data dir), `CameraOutput.java` (private FileProvider-like ContentProvider for ACTION_IMAGE_CAPTURE), and in MainActivity `pickMedia`/`takePhoto`/`attachMedia`. Permissions: READ_MEDIA_IMAGES/VIDEO (33+), READ_EXTERNAL_STORAGE (≤32), requested only from the user's tap or `phone_media allow` (Android's own dialog).
- UI: `lib/ui/gallery.dart` (showGallery, showAttachMenu); `BubbleBorder` and `Look.replyFill`/`bubbleRadius` in `look.dart`; `VideoBackdrop` (video_player) for `background.type == video`, with `dim`.
- Send fix (`engine._sendAndWait` + `chatgpt-page.js resend`): where user messages are countable, `status: sent` alone is not proof; after 6 s without a new user message the text is retyped and resent once per try. Checked in headless Chromium with a mock composer that drops the first send (it resent once, with no duplicate). Not checked against live chatgpt.com. The user's report ("msgs don't send sometimes", composer placeholder "Work with ChatGPT") is not reproduced here.
- Cursor: taps fire immediately; glide is visual only (`travelMs` 0 or 160–300 ms).
- Not verified on a device: camera capture, MediaStore listing and thumbnails, video background playback, the media permission flow, and the new send behaviour on the real page.

## Chat Fusion 4.9.0 Flutter (verified facts)

- Version 4.9.0+111; release arm64 APK (22.3 MB) builds and passes apksigner verify (test keystore). `flutter analyze` shows no errors; Dart 55 tests pass; 35 goldens.
- `_sendAndWait`: poll 250 ms; without a completion mark a reply is done after 4 unchanged polls plus 400 ms when it ends in a closed fusion-tool block, else 10 polls plus 800 ms.
- `chatgpt-page.js`: `thinkingText` clicks a collapsed `aria-expanded=false` "Thinking/Thought/Worked" toggle once per turn (skips `aria-haspopup`); `readMessage` returns `images` (img ≥160 px in the turn); `fetchImage`/`takeImage` download with page credentials. `Engine._keepImages` saves them to `<project>/images/`.
- `app_mod {file}` + `inlineLocalAssets` (relative script/link only; no `..`, no URLs). `app_navigate {path}` → `engine.openPath` → Space opens the project file or `StoragePage` (`lib/ui/storage.dart`, dart:io on /storage/emulated/0, needs All files access).
- Not verified on a device or on live chatgpt.com: the thinking toggle selector, image detection and download, the faster completion thresholds (a slow page could end a reply early; the second look guards this), and storage browsing on Android 11+.
- Open (from user report, not addressed): when the app is swiped away from recents, the run ends while ChatGPT keeps generating. The keep-alive foreground service runs during tasks, but the page lives in the activity.

## Chat Fusion 4.10.0 Flutter (verified facts)

- `run_code` (`lib/engine/coderun.dart`, `assets/bridge/coderun.html`): Pyodide v0.27.7 from cdn.jsdelivr.net plus JavaScript in a hidden WebViewController; read-only (no approval). The HTML was checked in headless Chromium (JS, numpy import, a Python traceback). Not checked in an Android WebView, where the controller is not attached to a view.
- Decision: no native python/node binaries (Android 10+ blocks running files from app storage; they would have to ship as jniLibs).
- 4.10.1: `run_code {files, save}` copies files into the Pyodide FS (project files under /project/) and back (the save step asks the user; 60 MB cap). Round trip checked in headless Chromium only.
- 4.10.2: queued steers left when a run ends are sent as a new message (`_task` finally); Live mode steers interrupt; Live pill detail is a ScrollView capped at 40% of screen height. Not device-tested.
- 5.0.0: Chat On Steroids UI (sidebar drawer `lib/ui/sidebar.dart`, `steroidsScheme` palette, flat replies, card composer). Verified bug: an unhandled WebView renderer death ended the app (Chromium crashpad abort, seen twice on an x86_64 emulator); fixed with a patched `webview_flutter_android` 4.14.1 under `third_party/` (`RenderGone`) and `Engine.onPageGone`; emulator check: killing the renderer left the app running. Live screen sharing via MediaProjection (`live/ScreenShare.kt`, LiveService type mediaProjection), `live_watch`, kept thoughts (`Item.thought`). Screen sharing, mic changes and live_watch are not device-tested; the cloud emulator runs without KVM and is too unstable for UI-driven Live tests.
- 4.11.0 (Live speed): early tool execution while streaming (`Engine.completeCalls`/`earlyOk`/`_earlyScan`; `test/speed_test.dart` measures ~1.5 s gain with a local SSE server); Live switches to a fast model setting (`liveFastSetting`) and restores it; `liveSettle` native settle-wait replaces the fixed 550 ms; `openAppVisibly` uses `waitUntil` polls; chained actions skip the look (`moreCalls`); screenshots only when `liveNeedsPicture`. Not device-tested; the ChatGPT page round trip still bounds per-step speed in page mode (API mode is fastest).
- 5.1.0 (Chat Fusion Flutter): native file_download (progress, SHA-256), file_import (ChatGPT reply file links via the signed-in page) and file_open (FileTools provider; APKs go to Android's installer). Downloads, imports and sent attachments land in the project's Space → Shared folder. live_* tools are offered whenever phone control is on and start Live by themselves. Not device-tested: file_import against real ChatGPT sandbox links, APK install flow, auto-started Live.
- 5.2.0: Learn to code (sidebar): per-language course chats with saved lesson progress (learn.json), revise/restart, a fresh chat with a recap when a chat gets long or limited; AI tool learn {language, action}. Thinking text also reads ChatGPT's side reasoning panel (selectors unverified on signed-in DOM).
