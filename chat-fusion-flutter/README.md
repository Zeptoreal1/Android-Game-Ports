# Chat Fusion 4.1 (Flutter, Material 3 Expressive)

A native Flutter rewrite of Chat Fusion. It sits next to the web-view app in `chat-fusion-android/`, which keeps working. It uses its own package name, `io.chatfusion.flutter`, so both can be installed side by side.

## 4.1 (this version): everything from the web-view app, plus execution modes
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
