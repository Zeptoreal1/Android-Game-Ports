# Chat Fusion 5.0.0 (Flutter, Material 3 Expressive)

A native Flutter rewrite of Chat Fusion. It sits next to the web-view app in `chat-fusion-android/`, which keeps working. It uses its own package name, `io.chatfusion.flutter`, so both can be installed side by side.

![Chat Fusion 4.2](../docs/flutter/promo-4.2.png)

## 5.0.0 — revamp, screen sharing, crash fix

- New look from Chat On Steroids (its own colours, dark and light, as the default; "Chat On Steroids colours" in Settings turns it off): a sidebar (swipe from the left or the sidebar button) with New chat, All chats, Space, Phone, Tools, the chat list with live status dots, Settings and a connection capsule. The chat header has a status dot, the chat name and a mono subtitle (project · mode · model). Replies are flat text, your messages a grey bubble, and the composer is one rounded card with attach, mode, model, mic and send. Screens slide in with springs.
- Crash fix: when a ChatGPT page's web renderer died (crash, or Android freeing memory), Chromium ended the whole app. The WebView plugin is patched (`third_party/webview_flutter_android`, `RenderGone.java`): the app keeps running, the dead page is dropped and a waiting chat reopens it. On an emulator, killing the renderer used to end the app; after the fix the app kept running and a new renderer started. Page script calls now time out (8 s) instead of hanging on a dead page.
- Live shares the whole screen (Android's "share your screen" prompt, MediaProjection): frames are ready at once, and games and videos (which send no accessibility events) are seen changing. If sharing is refused or stopped, Live keeps working with accessibility screenshots. On a screen that keeps moving, an action waits about 0.4 s instead of the 1.5 s maximum.
- Live keeps going by itself: `live_watch {seconds, for}` wakes the AI whenever the screen changes (at most every 4 s), for following a game, a video or a download; "(quiet)" replies are neither spoken nor shown. Short replies also appear as a dark caption by the pointer.
- Mic: listening restarts about 40 ms after each sentence (was 150 ms) and 30 ms after the AI stops talking (was 250 ms); a wedged recogniser is replaced.
- Thinking: each reply keeps what ChatGPT showed while it thought ("Thought for 12 s", tap for all of it), up to 8000 characters (was 700, and lost after the reply).
- Faster: the model is no longer chosen again through ChatGPT's menu on the second message of every new chat.
- Not tested on a phone: screen sharing and its consent flow, the mic timings, live_watch, and the new UI on a real device. On the emulator the app installed over 4.11 as an update and opened with the new UI.

## 4.11.0 — faster Live

- Tool blocks run the moment the AI finishes writing each one, while the rest of the reply is still coming (ChatGPT page and API). A test with a local streaming server measured the first tool finishing about 1.5 s before the reply ended.
- Live switches the chat to a fast (no-thinking) setting while it runs and switches back when it ends. It speaks the first sentence before the actions start.
- Fixed waits are gone: after each tap the app waits only until the screen stops changing (180 ms quiet, at most 1.5 s), and opening an app waits for the home screen and the app to appear rather than fixed 0.7 s + 1.2 s delays.
- Chained actions don't look at the screen between steps. Only the last one does.
- Screenshots go up only when they add something: a new app, a screen with little readable text, or when the AI asks (`live_look {force: true}`). Otherwise the AI reads the element list, which skips the image upload.
- Not tested on a phone: real timings, launcher detection, and the model switch on the ChatGPT page.

## 4.10.2

- **Messages in Live always send:** in Live, what you type goes out right away. A message typed just as a run ended (queued for a next step that never came) is now sent as a new message instead of waiting forever.
- **Full text:** the Live pill shows the AI's whole reply, scrollable and kept on the newest line, instead of cutting it off at 8 lines. In the chat, the reasoning and the code being written are open by default.

## 4.10.1

- **Python on your files:** `run_code {files, save}` copies phone files (`/sdcard/...`) or project files into Python at the same paths, so `open()` reads them. Files the code writes and lists in `save` are copied back after you approve.

## 4.10.0

- **Run Python and JavaScript:** new `run_code {language, code | file}` tool. Python 3.12 runs through Pyodide, with numpy, pandas, matplotlib and scipy loaded when the code imports them. JavaScript runs too. Both run in a hidden, sandboxed web view and return stdout, stderr and the last value. Python downloads once (about 10 MB) from cdn.jsdelivr.net. The shell (`exec`) is unchanged.

## 4.9.0

- **Faster turns:** the page is checked 4 times a second instead of 2.5. A reply that ends in a finished tool call is accepted after about 1 s of no change, down from about 7.5 s; other replies after about 3.3 s.
- **You can see what it's doing:** while ChatGPT writes a tool call, the status line names it with a line count ("Writing app_mod · 120 lines"). Tap it to see the code as it's typed. ChatGPT's folded "Thinking" section is opened in the page so its reasoning can be read.
- **No more lone "`" replies:** the start of a tool block that's still streaming is hidden.
- **Writing code normally:** `app_mod {file: "game/index.html"}` installs a game or tool written as normal project files. Local scripts and stylesheets next to the HTML are inlined. The AI is told to write files first instead of pasting a whole game into one call.
- **Message actions:** Copy and Retry under ChatGPT's replies. Press and hold your own message for Copy, Edit (puts it back in the box) and Select text. Your text no longer gets highlighted by accident.
- **Images:** images ChatGPT makes are saved into the project (`images/`) and shown in the chat. Tap one to zoom; it also has a Save to Downloads button.
- **Internal storage in Space:** browse the phone's storage, open files, save copies to Downloads, or ask ChatGPT about a file or folder. `app_navigate {path}` lets the AI open a file or folder for you ("take me to …").
- **Look:** reply bubbles are fully rounded (no sharp corner). The + menu has a thin outline like ChatGPT's model picker, dividers, and icons centred in round chips, with no heavy shadow.

## 4.8.0

- **Attach menu:** the + button opens a rounded menu with Camera, Photos and Files. Camera takes a photo with the phone's camera app and attaches it. Photos opens Chat Fusion's own gallery.
- **Gallery:** a rounded sheet with All, Photos and Videos tabs. It shows the newest items first, with video lengths and numbered multi-select (up to 10). It also has Browse files and a card asking for photo and video access on first use.
- **Photo and video backgrounds:** Settings → Customise → Background photo or video, with a Dim slider and a remove button. Videos play muted on a loop and pause while the app is in the background. app_customize accepts video paths, gallery ids (`image:123`, `video:45`) and `dim`.
- **Gallery for the AI:** the new `phone_media` tool does three things. `list` reads photos and videos by kind or name. `copy` copies one into the project and asks you first. `allow` shows Android's own permission dialog.
- **Bubbles:** your messages are rounded (22 by default) with a small tail at the bottom right. Replies take a soft tint of your bubble colour (pink bubbles give pink-tinted replies, not grey). `colors: {replies: "#…"}` now really colours them. Short replies no longer have extra space under the text.
- **Sending:** a pressed Send button no longer counts as sent by itself. If no new message appears on ChatGPT within 6 s, the message is typed again and sent once more, without duplicates. The Send button is also found in ChatGPT's newer composer, and "Stop dictation"/voice buttons are no longer mistaken for a running reply.
- **Cursor taps are instant:** the tap happens right away and the cursor glide (0.16 to 0.3 s) is only visual.

![Bubbles](../docs/flutter/20-bubbles.png) ![Attach menu](../docs/flutter/21-attach-menu.png)

## 4.7.0

- **Cursor you can follow:** every tap, swipe and text tap glides the cursor to the spot first, taking 0.28 to 0.75 s depending on distance, then presses there. Live Assist and phone control share one cursor.
- **Opening apps:** phone_open_app goes Home, glides the cursor to the app's icon and taps it. If the icon is not on the home screen it opens the app drawer. It launches the app directly only if the icon is not found, the tap did not open it, or `direct: true` was asked for.
- **Live pill:** rebuilt in Material 3 Expressive style. Status text is never cut off: the pill opens to show it, along with live captions of what the AI says and what it heard, then settles back. There is one pill: the phone pill stays hidden while Live runs.
- **Live rules:** Settings → Live Assist → Live rules. They are sent to the AI in every Live turn. You can edit, add or remove them, or go back to the defaults.
- **Replies:** fixed "ChatGPT said:ChatGPT" and stray "fusion-tool ``" from ChatGPT's newer page layout, both in the page reader and in the app. Replies now have a name label and a tonal bubble that stays readable on custom backgrounds.
- **Highlights:** app_highlight can find any control by the words on it (`find`, `tab`) and rings that control, not its section. There are new targets for the accent swatches, Dark theme, Wallpaper colours and Live rules.

![Live rules](../docs/flutter/13d-live-rules.png) ![Highlight by text](../docs/flutter/18b-highlight-find.png) ![Accent](../docs/flutter/18c-highlight-accent.png)

## 4.6.1

- **Colours:** app_customize takes `colors`, so the AI can paint buttons, the send button, chips, the tab bar, the composer, replies, cards, text, borders and the phone pill. Text on each colour stays readable automatically. Reset appearance clears them.
- **Persistent (until done):** the AI is told this is a long, thorough run. session_finish is refused while plan steps are open. The first finish gets one review pass (re-read the request, test, polish). The second must list what was verified. The continuation limit now counts only stops in a row where no work was done.
- **Files:** text in the Space file viewer and editor is bigger (17 by default). There is a Text size slider in the file's menu, saved for all files.

![Colours](../docs/flutter/19-colours.png) ![File text](../docs/flutter/10d-space-text.png)

## 4.6.0: audit fixes and app control

- **Fixes:** all findings of the 4.4.0 source audit, including safe saves with backup and recovery, turn deadlines, the `update_plan` "missing text/status" error, attachments, pickers, speech, and Downloads export.
- **Screenshots and taps:** screen work now runs on the main thread, which is the likely cause of "screenshot failed". A single cursor glides to each tap instead of flashing.
- **Pill:** Material 3 Expressive, with live text of what the AI is doing. It expands for details and collapses again.
- **Thinking:** shows ChatGPT's current activity line, for example "Checking browser environment".
- **Replies:** an unfenced `fusion-ui {...}` now renders as UI, and `==text==` is highlighted.
- **App control:** the AI can change the background (colour, gradient, image or a mod), font, size, corners and bubble colour. It can add HTML/CSS/JS mods (a panel, the background, or a card in Chats), highlight any control, switch screens and change settings. Permission settings ask you first. Settings → Customise resets everything. Mods run in a sandboxed web view; Android cannot load new Java or Kotlin code while running.
- **Tests:** Dart 43 pass, Kotlin 30 pass, 27 screen goldens. Not run on a device.

![Fusion-ui fallback](../docs/flutter/15-fusion-ui-fallback.png) ![Activity](../docs/flutter/16-thinking-activity.png) ![Customised](../docs/flutter/17-customised.png) ![Highlight](../docs/flutter/18-highlight.png)

## 4.5.0: Live Assist (with parts of Joyride)

Live Assist is a mode in the mode selector. The AI watches the screen, talks and listens continuously, points at things, draws temporary highlights, arrows and labels, and taps, swipes, types and navigates while you keep using the phone. It runs on the chat's AI provider (your ChatGPT account in the built-in page, or any OpenAI-compatible API or local model), so it is free in Chat Fusion. The provider may charge for what it processes.

- **Screen:** screenshots come from the accessibility service only while a session runs. Accessibility events mark the screen dirty. Capture is adaptive: every 0.5 s while things change, then 1.2 s, then 2.5 s when idle, and never without a change. Each frame is reduced to a 24-column grey fingerprint; a repeat is dropped instead of sent. Kept frames are 720 px wide JPEG q65. The AI gets a screenshot only when the screen changed since it last looked, plus a compact element tree.
- **Voice:** Android speech recognition restarts after every phrase, so there is no mic button to press. Replies are spoken. While a reply plays, an echo-cancelled microphone stream (VOICE_COMMUNICATION, AEC, noise suppression) watches for you talking over it: speech 12 dB above the reply's residual and above -42 dBFS for 300 ms stops playback. What you say then redirects the AI at once. Joyride's VoiceSpectrum and VoiceBars drive the level bars.
- **Overlays** (accessibility overlays; no "draw over apps" permission): Joyride's pointer with its cursor art, ink (strokes and captions that expire), and announcement banner, all untouchable. A small draggable pill shows the status dot, what it is doing, the voice bars, and buttons for pause watching / actions off / mute / end.
- **You come first:** touching the screen cancels a held gesture, and the AI is refused for 1.5 s after your last touch. Actions marked by words like send, post or call pause 4 s for review. Pay, buy, delete and the like wait for an explicit Allow, by button or by saying yes or no. Password and PIN fields are refused.
- **Ending:** the pill's end button, the notification's End action, the chat's Live bar, screen off, turning off phone control, or the optional time limit. Capture stops first: the watcher is cancelled, pending frames fail, and every capture checks the session.
- **AI provider** (Settings): ChatGPT (web page) or "API or local", meaning any `/chat/completions` endpoint with streaming, such as Ollama `http://127.0.0.1:11434/v1` or LM Studio `http://127.0.0.1:1234/v1`. The key is stored encrypted. Older screenshots are dropped from the API history.

### What comes from Joyride

[Joyride](https://github.com/fundotinc/joyride) is MIT (Copyright (c) 2026 Thomas Dimson and contributors); its licence ships in `assets/licenses/joyride.txt`, and each ported file says what changed.

| Joyride | In Chat Fusion | How |
|---|---|---|
| CursorIdle, InkMarks, VoiceBars, VoiceSpectrum, cursor.png | live/ same names | as is (package only) |
| SkydivePointer, SkydiveInk, SkydiveAnnouncement, SkydiveBubble | LivePointer, LiveInk, LiveAnnouncement, LiveBubble | renamed, Chat Fusion strings |
| SkydiveGesture, SkydiveEditor, SkydiveOverlays | LiveGesture, LiveEditor, LiveOverlays | adapted: hosted by our accessibility service, node-only editor |
| InkMarksTest, CursorIdleTest, VoiceBarsTest, VoiceSpectrumTest | android/app/src/test | ported, all pass |
| ChatLogin, SkydiveSignaling, SkydivePeer, SkydiveVideo, kernel/runtime | not used | they sign in with OpenAI's Codex CLI client id and call the undocumented `chatgpt.com/realtime/sd` endpoint as a macOS client, which gets around Skydive's account and platform limits |

Chat Fusion's own: LiveSession (state, events, user priority, confirmations), LiveCapture (adaptive capture and fingerprint dedupe), LiveVoice (continuous recognition, TTS, barge-in), LiveControls, LiveService (microphone foreground service and notification), and the Dart side (`lib/engine/live.dart`, `lib/engine/api.dart`, `lib/ui/live.dart`).

### Tests and measurements (build machine, no phone)

- Kotlin (`./gradlew :app:testDebugUnitTest`): 26 pass. That is Joyride's 11, plus 13 for the fingerprint, barge-in and password fields, plus 2 benchmarks.
- Dart: 23 pass, including 9 for the SSE parser, API history, confirmation words, the element under a tap, the stroke shapes and the spoken text.
- JVM cost per 720×1600 frame fingerprint: 0.9 ms; compare 1.1 µs; barge-in check per 20 ms audio frame: 0.9 µs. This is the build machine's JVM, not a phone.
- On a phone, `liveStats` (bridge) reports screenshots, kept, duplicates, average capture / encode ms, average KB and gesture ms. Those numbers are not measured yet.

## 4.4.0
- **Writing blocks:** ChatGPT can answer with a ```` ```writing ```` block (first line `# Title`, Markdown inside). It shows as a document card with copy and share; tap it for a full-screen editor with undo, redo, copy, share, version history (ChatGPT's versions and your edits, with restore) and an "Ask ChatGPT" bar that sends the current text with your request. A revised block with the same title becomes the next version. Edits save on their own.
- **Files:** opening a file in Space gives an editor (saves as you type, undo/redo, copy, share, Markdown preview, open web pages, save to Downloads) with an "Ask ChatGPT to change it" bar.
- **Space:** folders open in place as a tree with arrows and guide lines; the header shows file count and size, search, a + for new files and folders, and a menu (sort, collapse, new chat in the project, refresh).
- **Composer:** fixed the gap between the message bar and the keyboard (the bar read the keyboard height from a place where it was always zero); the hint stays on one line.

## 4.3.0
- **Space tab:** every project's folder and the files ChatGPT wrote. Tap a file to preview it (code, Markdown, images, web pages); tap "Change with ChatGPT" to start a chat that edits it; hold a file (or use the download button) to copy it into the phone's Downloads. The diff page has a Preview button for the changed file.
- **Header:** the "Chat" title and the "???" pill are gone; the chat's name is the title, with project and mode below. The glowing turning edge from the old pill is now on the model chip.
- **Composer:** every control sits on the same centre line as the send button.
- **Working outside the app:** each run keeps a foreground service on; the ChatGPT page always reports itself as visible, so it keeps streaming in the background; approvals can be answered from the overlay pill when the app isn't open.
- **Overlay pill:** a small floating pill (pulsing dot, current step, a button to return to the app, a Stop button, Allow/Deny when asked) replaces the full-width bar. After a run that used phone control, the app comes back to the front ("Come back when done" in Settings).
- **Faster:** replies are checked twice as often and a finished reply is detected sooner; phone actions time out after 25 s instead of 90.
- **Replies:** tables in ChatGPT replies render as tables; a half-written tool call ("fus…") at the end of a reply is hidden.

## 4.2.1
- **Text:** Inter for the whole app and JetBrains Mono for code (both SIL Open Font License, bundled in `assets/fonts` with their licences); replies are a little larger with more line spacing.
- **Diffs:** changed lines grouped into rounded green/red blocks with a little space between them, a file header with +/− badges, and section breaks as small pills.
- **Screenshots:** the accessibility service is now called "Chat Fusion 4 phone control", so it can't be confused with the older web-view app's service of the same name. If phone control is off, a failed "look at the screen" step shows a "Turn on phone control" button. If Shizuku is allowed, screenshots fall back to `screencap` through Shizuku.
- **Persistent mode:** the long-running mode (until done, or 30 min to 24 h) is now called Persistent (it was Always-On). The Phone page's keep-alive switch is now "Keep the app alive".

## 4.2
- **Chat:** "Chat" header with a frosted "???" pill; replies full width; tool calls shown as readable steps ("Ran a command", "Edited INDEX.md +8 −3") with inline diffs; a changes card after each turn with a full green/red diff view; visible reasoning while ChatGPT thinks; a round pause button and time left in timed runs.
- **Fixes:** stale or repeated replies and endless "Thinking" (fresh-reply detection), raw code and tool JSON showing while streaming, laggy toggles (theme rebuilt only when the look changes, saves throttled). ChatGPT is told not to use emoji.
- **UI in replies:** ChatGPT can answer with a `fusion-ui` JSON block (stats, lists, progress, tables, callouts, chips, buttons that send a message, code, images, web previews) and the app renders it.
- **Timed Persistent mode** (called Always-On in 4.2): work for 30 min to 24 h; each time ChatGPT stops, the app sends the continue prompt with a checkpoint until the time is up.
- **GitHub:** connect with a fine-grained token, import a repository as a project, review changes, open a pull request (always with your approval).
- **Model sheet:** current choice card, model cards with tags and a sliding reasoning track.
- **Not verified yet:** GitHub calls against the real API, timed runs over hours, and everything on a device.

## 4.1: everything from the web-view app, plus execution modes
- **UI:** a revamp with a single tonal colour family (`tonalSpot`), so nothing clashes:
  - A floating pill navigation bar (Chat, Chats, Phone, Tools, Settings) with spring-animated labels and badges.
  - Chats has search, project chips, pinned and date groups, status shapes and nested helper chats.
  - The chat has a plan card, collapsible "Worked · N steps" timelines and rounded code cards with syntax colours and copy.
  - Run controls: Pause/Resume, Redirect, Stop, plus a continuation counter.
  - A model sheet with shaped model cards and a four-tile reasoning picker.
- **Execution modes** (per chat, with a default in Settings):
  - Normal.
  - Always-On: continues with the exact prompt "Continue working from where you left off…" plus a checkpoint (plan, modified files, latest results). It stops on session_finish, a denial, the continuation budget, the time budget, or repeated identical replies, and retries connection errors with backoff.
  - Steer: messages sent while it works interrupt at the next boundary.
  - Parallel: helper chats.
  - Plan: waits for your approval.
  - Steering is also forwarded to helper chats.
- **Ported natively** (Java, `android/app/src/main/java/io/chatfusion/flutter/`): phone control (accessibility), screenshots, Shizuku, phone files, Termux tunnel, MCP server, persistent mode, floating bubble, voice, crash log.
- **Screenshots:** a shared capture thread with a shorter hide delay. The Phone page has a before/after latency benchmark that runs real captures on the device.
- **MCP server:**
  - Streamable HTTP with version negotiation (2025-06-18, 2025-03-26, 2024-11-05), tools/list with JSON schemas and annotations, tools/call, ping and cancellation.
  - ChatGPT reaches it as a custom connector through a tunnel; the secret path `/mcp/<token>` is the authentication ("No authentication" in ChatGPT), as in Chat On Steroids.
  - Tokens are stored encrypted with an Android Keystore key.
- **Tool builder:** create, edit, validate, test, register, enable or disable, roll back, export, import and logs. Scripts run in a sandboxed WebView with no network. It can be driven by ChatGPT or from the Tools page.
- **Projects and helper chats** (the `agents` tool), with up to three chats talking to ChatGPT at once.

## Not verified yet
No device or ChatGPT account was available where this was built. These are compiled and unit/render tested only:
- Real ChatGPT runs.
- The MCP connector from ChatGPT.
- The tunnel.
- Accessibility control.
- The benchmark numbers.

## Build
```
flutter pub get
KEYSTORE=/path/release.keystore KEYSTORE_PASS=… KEY_ALIAS=… flutter build apk --release --target-platform android-arm64
flutter test                          # engine tests
flutter test --update-goldens test/screens   # renders the screens to test/screens/out/
```
Without `KEYSTORE`, the release build is signed with the debug key.
