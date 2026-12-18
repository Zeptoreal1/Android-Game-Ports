# Chat Fusion 4 (Flutter, Material 3 Expressive)

A native Flutter rewrite of Chat Fusion. It sits next to the web-view app in `chat-fusion-android/`, which keeps working. It uses its own package name, `io.chatfusion.flutter`, so both can be installed side by side.

## Stage 1 (this version)
- **UI:** Material 3 Expressive, from the official `material_ui` package:
  - Expressive variants for icon, filled, text, outlined and elevated buttons and FABs.
  - The Expressive `LoadingIndicator`.
  - `MaterialShapes` with `MaterialShapeBorder`: tool cards morph between shapes as their state changes.
  - The Expressive colour scheme, with Material You wallpaper colours on Android 12 and later.
  - Built here because the library doesn't ship them yet: connected button groups, a shape-morphing send/stop button and spring motion (`lib/ui/expressive.dart`).
- **Engine** (`lib/engine/`), ported from the web-view app:
  - The ChatGPT page driver (`assets/bridge/chatgpt-page.js`, unchanged) runs in a WebView.
  - The tool protocol (`fusion-tool` / `fusion-result`) and the first-message prompt and reminder.
  - Send retries, reply reading with no time limit, and switching to Instant at the usage limit and back.
  - Tools: read, find, write, edit, exec, ask_user_to_run, update_plan, session_finish. Writes and commands ask first by default.

## Not in stage 1 yet (still in the web-view app)
Phone control (accessibility), screenshots, Shizuku, Termux tunnel, MCP server, tool builder, persistent mode, voice, projects, sub-agents, phone files.

## Build
```
flutter pub get
KEYSTORE=/path/release.keystore KEYSTORE_PASS=… KEY_ALIAS=… flutter build apk --release --target-platform android-arm64
flutter test                          # engine tests
flutter test --update-goldens test/screens   # renders the screens to test/screens/out/
```
Without `KEYSTORE`, the release build is signed with the debug key.
