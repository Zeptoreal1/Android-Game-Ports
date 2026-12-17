# Chat Fusion (Android)

One Android app that merges two desktop apps:
[Chat On Steroids](https://github.com/totec448-spec/chat-on-steroids) and
[Codex ChatGPT Web](https://github.com/miuuyy/codex-chatgpt-web). Both use your signed-in ChatGPT
web session; Chat Fusion does the same inside the app, on your phone.

## What came over

| From | Feature | On Android |
| --- | --- | --- |
| Codex ChatGPT Web | Web model catalog (Luna, 6.2 / 6 / 5.6 Sol, Pro) with efforts | Chosen in ChatGPT's own picker before the first message; reports when your account lacks it |
| Codex ChatGPT Web | Browser-only, Full harness, Zero Risk modes | Same three modes. Zero Risk copies prompts for you to paste and never operates the page |
| Codex ChatGPT Web | Temporary Chat by default, five-tab cap, browser smoke test | Same |
| Chat On Steroids | Project folders, related (context-only) folders, chats by date, pin, move with undo | Same, in the app's private workspace |
| Chat On Steroids | Tools: read, find, write/edit, commands, step for you, task plan, workers, session finish | Same names; commands run in Android's `/system/bin/sh` as the app's sandbox user |
| Chat On Steroids | Approvals, read-only mode, chats-at-once limit, goal mode, corrections while running | Same |
| Chat On Steroids | Command output dock, why-stuck row, Compact & Resume | Same |
| Chat On Steroids | Phone notifications: ntfy and your own Telegram bot (`/status`, `/stop`, `/deny`) | Plus Android notifications. Nothing can be allowed remotely |

## How it works

- `MainActivity` hosts the app UI (`assets/app`) and up to five ChatGPT WebViews, one per chat or
  worker. ChatGPT pages get **no** JavaScript interface; the app drives them with
  `evaluateJavascript` and polling only (`assets/bridge/chatgpt-page.js`).
- On desktop, tools reach ChatGPT through an MCP connector and tunnel. A phone can't host that, so
  Full harness uses a text protocol instead: ChatGPT answers with `fusion-tool` JSON blocks, the app
  runs them (asking first when settings say so) and sends `fusion-result` blocks back.
- `NativeBridge` confines every file path to the workspace and is exposed only to the app UI.

## Not ported

Desktop control, browser extension, SSH projects, git commit UI, skills/plugins, pets and the 13
UI languages. Python, Node and git aren't on stock Android; for those, ChatGPT hands you a *step for
you* (for example in Termux).

## Limits

- Google blocks its sign-in inside embedded browsers. Use email sign-in for ChatGPT.
- It drives the ChatGPT web page, not a public API. When ChatGPT changes its page, selectors in
  `chatgpt-page.js` may need updating. Your plan's limits and OpenAI's terms apply.

## Build

```bash
ANDROID_HOME=/path/to/sdk ./build-apk.sh    # -> build/chat-fusion.apk (needs platform 35 + build-tools 35)
```

No Gradle download is needed. `build.gradle` is kept for Android Studio. CI:
`.github/workflows/chat-fusion-android.yml` builds the APK and takes emulator screenshots.

Browser preview: serve `app/src/main/assets/app/` and open `index.html`. `preview-bridge.js` swaps
in an in-memory workspace and a scripted stand-in for ChatGPT. Inside the APK it does nothing.
