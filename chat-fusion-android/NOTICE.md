# Notices

Chat Fusion is a mobile port that merges ideas and behavior from two MIT-licensed projects.
It contains new code written for Android; it reuses their designs, feature set and the ChatGPT
page selectors they document, not their Electron code.

- **Chat On Steroids** — https://github.com/totec448-spec/chat-on-steroids
  MIT License, Copyright (c) 2026 Chat On Steroids contributors
- **Codex ChatGPT Web** — https://github.com/miuuyy/codex-chatgpt-web
  MIT License, Copyright (c) 2026 codex-chatgpt-web contributors
- **Phosphor Icons** (icon font subset in `assets/app/fonts/`) — https://phosphoricons.com
  MIT License, Copyright (c) 2023 Phosphor Icons; full text in `assets/app/fonts/PHOSPHOR-LICENSE.txt`

Permission is hereby granted, free of charge, to any person obtaining a copy of this software and
associated documentation files (the "Software"), to deal in the Software without restriction,
including without limitation the rights to use, copy, modify, merge, publish, distribute,
sublicense, and/or sell copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all copies or
substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT
NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND
NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM,
DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT
OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.

Not affiliated with or endorsed by OpenAI. ChatGPT and Codex are OpenAI trademarks.

## Shizuku API (client library)
`app/libs/shizuku-{api,provider,shared,aidl}-13.1.5.jar` are the compiled classes of
dev.rikka.shizuku 13.1.5 (https://github.com/RikkaApps/Shizuku-API), MIT License,
Copyright (c) RikkaW. `app/compile-only/androidx-annotation-1.3.0.jar` (Apache License 2.0)
is used only at compile time and is not packaged.
