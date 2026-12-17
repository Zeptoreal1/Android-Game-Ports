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
| Chat On Steroids | UI design: sidebar, activity rows with diff/shell tags, Working-for timer, plan dock, effort slider, sub-agents, Phosphor icons | Rebuilt in the app's WebView UI with the same tokens and icon font |
| Chat On Steroids | Desktop control | **Phone control** through an Android accessibility service (below) |

## Phone control

Turn on *Chat Fusion phone control* in Android Settings → Accessibility. On Android 13+ a sideloaded
app's switch may be greyed out: App info → ⋮ → *Allow restricted settings*, then try again.

ChatGPT then gets `phone_observe` (on-screen elements plus a screenshot, attached to the next
message as an image), `phone_tap`, `phone_long_press`, `phone_swipe`, `phone_type`, `phone_key`,
`phone_open_app`, `phone_list_apps` and `phone_wait`. *See the screen* and *Act on the phone* are
each Ask / Allow / Off. While the app is in the background, approvals appear on an overlay bar that
also has a Stop button. The **+** menu can screenshot another app and attach it to your message.
Screenshots need Android 11+. Apps that block screenshots stay black. ChatGPT is told never to enter
passwords, payment details or one-time codes.

### Floating bubble, tap ring and voice

- **Floating bubble** (+ → Share screen): stays over every app. Messages typed or spoken there go
  to the current chat with a screenshot of the app underneath; replies appear in the bubble.
- **Tap ring**: every tap or swipe ChatGPT makes shows a ring on screen.
- **Voice**: the send button becomes a mic when the box is empty (Android speech recognition).
  *Live voice* (+ menu) listens, sends, reads the reply aloud with text-to-speech, and listens again.
  The ChatGPT page may also use the microphone for its own voice mode.
- **Attach files** (+ menu): up to 10 files, 25 MB each, uploaded to ChatGPT with the next message.

## Sign-in

- **Sign in**: opens ChatGPT's login page in the app and returns as soon as you are signed in.
  "Continue with email" works.
- **Use my computer's session**: paste the `cookie` request header from a signed-in desktop browser.
  This is for accounts that use Google or a passkey.
- Passkeys (WebAuthn) and Google sign-in can't work inside a third-party Android WebView. The app
  now shows a message instead of crashing when the passkey button is pressed.

## Stability

A crashed WebView renderer no longer takes the app down (`onRenderProcessGone`). ChatGPT pages are
capped at 4, idle ones close after 2 minutes and reopen from their saved conversation URL, and the
UI renders in batches. An uncaught Java crash is saved and shown on the next launch.

## How it works

- `MainActivity` hosts the app UI (`assets/app`) and up to four ChatGPT WebViews, one per chat or
  worker. ChatGPT pages get **no** JavaScript interface; the app drives them with
  `evaluateJavascript` and polling only (`assets/bridge/chatgpt-page.js`).
- On desktop, tools reach ChatGPT through an MCP connector and tunnel. A phone can't host that, so
  Full harness uses a text protocol instead: ChatGPT answers with `fusion-tool` JSON blocks, the app
  runs them (asking first when settings say so) and sends `fusion-result` blocks back.
- `NativeBridge` confines every file path to the workspace and is exposed only to the app UI.

## Not ported

Browser extension, SSH projects, git commit UI, skills/plugins, pets and the 13
UI languages. Python, Node and git aren't on stock Android; for those, ChatGPT hands you a *step for
you* (for example in Termux).

## Limits

- Google and passkeys don't work in embedded browsers; use email sign-in or *Use my computer's session*.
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

## v3.5: tool builder, MCP server, persistent mode, phone files

- **AI Tool Builder** (`assets/app/tools.js`). ChatGPT can make its own tools with these management tools: `tool_create`, `tool_edit`, `tool_validate`, `tool_test`, `tool_register`, `tool_execute`, `tool_list`, `tool_inspect`, `tool_enable`, `tool_disable`, `tool_delete`, `tool_rollback`, `tool_export`, `tool_import` and `tool_logs`.
  - **Tool types.** A tool is either a workflow (existing tool calls with `{{param}}` / `{{steps.N.result.x}}` / `{{prev.x}}` templates) or a script (JavaScript run in a blob Web Worker).
  - **Sandbox.** The worker inherits the page CSP: `connect-src 'none'` blocks network access and `script-src 'self'` blocks `eval`. It cannot reach the native bridge. Its only way out is `call(tool, args)`, which goes through the normal permission settings and approvals. Limits: a 20 s timeout (up to 60 s), 40 calls per run and 20 KB of output.
  - **Permissions.** Calls are limited to the tools a custom tool declares. `tool_*`, `agents`, `update_plan`, `session_finish` and theme changes can never be granted.
  - **Lifecycle.** A tool must pass validation and a test of its current version before it can be registered, and the user approves registration. Test runs ask before any step with side effects. Edits keep up to 20 earlier versions for rollback and disable the tool until it is tested again.
  - **Where tools appear.** Registered tools are listed in the prompt, the reminder and the MCP manifest. Settings → Tool Manager shows source, schema, permissions, versions and logs.
- **MCP server** (`McpServer.java`). Streamable HTTP with JSON responses at `POST /mcp` on the local network: `initialize`, `ping`, `tools/list`, `tools/call` and batches. It requires a Bearer pairing token, refuses requests that carry an `Origin` header and has no TLS. Tool calls run through the app's executor, and screenshots are returned as image content.
- **Persistent mode** (`KeepAliveService`). A specialUse foreground service with a Stop action. Optional check-ins ask ChatGPT on a timer whether it has anything useful to say; when it does, the answer is shown in a notification and the bubble, or spoken.
- **Phone tools:** `phone_double_tap`, `phone_drag`, `phone_find`, `phone_wait_for`, `phone_state` and `phone_sequence`. Stop also cancels any gesture in progress.
- **Phone files:** `phone_files` on `/sdcard` after the user grants "All files access". `Android/data` and `Android/obb` are refused, deletes always ask, and standard top-level folders can't be deleted.
- **Themes:** `theme_set`, `theme_get` and `theme_reset`. Only colour and radius CSS variables can be set, with solid colours only (gradients are rejected). Reset is in Settings.

## v3.6: public MCP for ChatGPT, Shizuku, permissions, reliable sending

- **Public MCP access.**
  - The token can be put in the path (`/mcp/<token>`) for clients that can't send headers, such as ChatGPT developer-mode connectors (No authentication).
  - The MCP sheet starts a Cloudflare quick tunnel in Termux through RUN_COMMAND. The script sends the `trycloudflare.com` address back through `chatfusion://tunnel?url=…`; that link is not BROWSABLE, so web pages can't trigger it.
  - The app verifies the address without sending the token. An unauthenticated POST must return 401 with this server's random `X-Chat-Fusion-Instance` header.
  - More than 20 wrong tokens a minute get 429.
  - "Ask before every MCP action" is on by default.
- **Shizuku** (`ShizukuBridge`). Adds the `shizuku_exec` tool, which runs commands as shell or root through the user's Shizuku app; it asks first by default. It also has buttons to turn on phone control and all files access. `Shizuku.newProcess` is private in API 13, so it is called through reflection.
- **Permissions screen.** Shows accessibility, microphone, notifications, all files access, battery exemption, Shizuku and Termux in one place. When Shizuku is connected, one button grants them all.
- **Sending:**
  - Retries for up to about 40 s while the ChatGPT composer loads, reloading the page once.
  - If the message didn't go out (stuck Send, page reset), it gets up to 3 more tries; the last one reloads the page.
  - `__fusion.resend` never re-sends once a new user message has appeared, or once the driver has confirmed the send with an empty composer.

## v3.6.2: themes and the model default

- **Themes.**
  - `theme_set` takes an accent colour (and optionally a page colour) and builds a complete palette for dark and light mode: page, cards, text, muted text, borders, buttons, your message bubble, headings and links.
  - Settings → Appearance has the same controls: accent colour, text style (neutral, soft, tinted, accent), your message bubbles (plain, tinted, accent), and particles (off, dots, snow, bubbles, stars, confetti, rain, fireflies) with an amount.
  - Colours that fail a contrast check, and gradients, are refused, and nothing changes. Every change shows Undo.
  - Particles are a canvas behind the UI capped at 56 particles. They pause when the app is hidden and stay off with reduced motion.
- **Model default.** Instant only appears in ChatGPT's picker after the usage limit is reached. Chats now start on ChatGPT's current model and switch to Instant when the limit shows up. A chat switched that way goes back to ChatGPT's model as soon as Instant has disappeared from the picker.
