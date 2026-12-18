# Chat Fusion 4.4.0 (Flutter, Material 3 Expressive)

A native Flutter rewrite of Chat Fusion. It sits next to the web-view app in `chat-fusion-android/`, which keeps working. It uses its own package name, `io.chatfusion.flutter`, so both can be installed side by side.

![Chat Fusion 4.2](../docs/flutter/promo-4.2.png)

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
