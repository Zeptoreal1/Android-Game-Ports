<img src="https://raw.githubusercontent.com/miukyo/rolauncher/refs/heads/main/public/logoWhite.png" height="300px" />

# RoLauncher (with an Android / mobile port)

> [!NOTE]
> **This folder is a fork of [miukyo/rolauncher](https://github.com/miukyo/rolauncher)** (MIT, © Muhammad Aliy Hijja Zaid).
> The first commit that adds it is the upstream source unmodified; every change after that is the Android port.
> The original README is kept below. The Android sections are new.

## 📱 Mobile vs desktop

![Desktop vs Android phone comparison](docs/mobile/comparison.png)

*The desktop row is the upstream layout. The phone row is the same Solid UI with phone-only layout rules. Both were rendered with invented placeholder data, not a real account. Upstream's own desktop screenshot with real data is [here](https://github.com/user-attachments/assets/b44a3dd3-bab2-454e-bec1-e749580dfaa3).*

| | Desktop (upstream) | Android (this fork) |
| :--- | :--- | :--- |
| UI | Solid + Tailwind in a pywebview window, min 1000×600 | **Same UI** in an Android WebView. `max-md:` rules only apply below 768 px wide, so the desktop layout is unchanged (element geometry checked against the upstream build). |
| Backend | Python (`backend/`) in pywebview | **The same Python backend** under [Chaquopy](https://chaquo.com/chaquopy/) (Python 3.13, same `uv.lock` pins where Android builds exist). A JS shim provides the same `window.pywebview.api.*` promises. |
| Login | pywebview window on roblox.com, reads `.ROBLOSECURITY` | The real roblox.com **Log in / Sign up** page in `LoginActivity` (Cancel, Sign up switch, loading bar, Retry on network errors). **Quick Sign-in** reuses the session already in the Roblox app. The cookie is read through `CookieManager`, then wiped from WebView storage. |
| Account storage | SQLite + Fernet, key from a machine fingerprint | SQLite + Fernet, **key wrapped by Android Keystore**, excluded from backup and device transfer. |
| Play / Join server / Join friend | `roblox-player:` URI with an auth ticket, opens RobloxPlayerBeta.exe | Roblox's documented `roblox://placeId=…&gameInstanceId=…&accessCode=…&linkCode=…` / `roblox://userId=…`, sent only to the official Roblox app (version detected; opens Google Play if it's missing). Failures show on the launch overlay. |
| Place ID / Universe ID / links | n/a | Type or paste a Place ID, Universe ID, roblox.com game link (also `privateServerLinkCode`), `roblox://` link or `roblox.com/share` link into search, or **Share** it to RoLauncher from another app (also on desktop for search). |
| Game shortcuts per account | `.lnk` on the desktop with a `.ico` | **Pinned home-screen shortcut** with the game icon |
| Live friend presence | SignalR websocket | Same (signalrcore, with the pure-Python msgpack 1.0.2 vendored) |
| Navigation | Home / Friends buttons | Same, plus **Android Back** (closes a dialog, then returns to the previous tab) |
| Auto-updater, single-instance check, CLI | Windows `.exe` swap / psutil / MessageBox | Not used. Updates come with a new APK. |

### Signing in

Tap **Login**, or **Create account** for a new one. Roblox's own page opens inside RoLauncher, and you type your password there, not into RoLauncher.
**Already signed in to the Roblox app?** On that page tap **Quick Sign-in**. Then in the Roblox app go to **Settings → Quick Log In** and enter the code shown.

### Real data (live Roblox API, phone size)

| Login | Search | Open by Place ID | Live servers |
| :---: | :---: | :---: | :---: |
| ![](docs/mobile/live/01-login.jpg) | ![](docs/mobile/live/04-search-games.jpg) | ![](docs/mobile/live/05-place-id-game.jpg) | ![](docs/mobile/live/06-live-servers.jpg) |

*This is the real UI and the real Android Python backend, running in Chromium against live roblox.com APIs (`android/tools/live-shots.cjs`). There's no account, so the empty account picture is a labelled guest stand-in. Home rows (friends, continue, favorites, recommendations) need a signed-in account and are not shown.*
How the launcher hands gameplay to the official client, what was verified, and what wasn't: **[docs/android-integration.md](docs/android-integration.md)**.

### Private servers

| Phone | No servers / signed out | Desktop |
| :---: | :---: | :---: |
| ![](docs/mobile/private-servers-phone.jpg) | ![](docs/mobile/private-servers-phone-empty.jpg) | ![](docs/mobile/private-servers-desktop.jpg) |

*Each private server card shows its name, owner, a Live, Empty or Full badge, who's in it, how full it is, and a Join button. The bar on top joins a pasted private-server invite or share link. Roblox lists only private servers your account owns or was invited to, so these servers are **sample data** for layout. The empty state shows what a guest sees.*

### ⚠️ Android limitations (read these)

- **The game runs with the account signed in to the Roblox app.** The mobile Roblox app has no `roblox-player:` ticket hand-off, so switching accounts in RoLauncher changes what you *browse* (friends, favorites, servers, votes). It doesn't change who joins the game. Sign in to the matching account in the Roblox app too.
- Joining a server, a friend or a private server uses Roblox's documented deep-link parameters. The links are built from live server data, but the hand-off into the Roblox app **hasn't been tested on a real phone with a real account yet**. No gameplay screenshots exist.
- **Security change vs upstream:** upstream sends most API calls to the third-party mirror `roproxy.com`, and its cookie jar isn't domain-scoped, so the `.ROBLOSECURITY` cookie goes there too. The Android build sends everything to `roblox.com` instead (`android/app/src/main/python/android_main.py`).
- Roblox may show a captcha during login, which you complete on the page. A real sign-in on a phone **hasn't been tested yet**.
- The APK is ~42 MB because it bundles a Python runtime (arm64-v8a + x86_64).

### 🛠️ Building the Android app

Needs Bun (or npm), JDK 17 and the Android SDK (`ANDROID_HOME`).

```bash
cd RoLauncher
bun install
bun run build:web                 # upstream vite build -> dist-frontend/index.html
cd android
./gradlew assembleDebug           # app/build/outputs/apk/debug/app-debug.apk
./gradlew assembleRelease         # signed with ROLAUNCHER_KEYSTORE* env vars if set, else the debug key
```

Debug APKs also take two test launch extras that never touch a real account:

```bash
adb shell am start -n io.rolauncher.android/.MainActivity --ez selftest true   # backend self-test, logcat tag RoLauncher
adb shell am start -n io.rolauncher.android/.MainActivity --ez demo true       # placeholder data, for layout screenshots
```

`android/tools/layout-shots.cjs` renders the desktop and phone layouts in Chromium with the same demo data (`node android/tools/layout-shots.cjs dist-frontend out/`).
The [RoLauncher Android workflow](../.github/workflows/rolauncher-android.yml) builds both APKs, boots a Pixel 7 emulator, runs the self-test and saves screenshots.

### Where the port lives

```
RoLauncher/
├── frontend/            upstream UI + max-md: phone rules, Android Back hook
├── backend/             upstream Python; mapping/database.py and mapping/utility.py gained Android branches
└── android/
    ├── app/src/main/java/io/rolauncher/android/   MainActivity (WebView + bridge), LoginActivity, RoBridge (Keystore, deep links, shortcuts)
    ├── app/src/main/python/                       android_main.py (entry/dispatcher), webview.py (pywebview stand-in), vendored msgpack
    ├── app/src/debug/assets/demo-api.js           placeholder backend for screenshots
    └── tools/layout-shots.cjs                     desktop/phone render script
```

---

*Everything below is the original upstream README.*

# RoLauncher

<img width="1919" height="1003" alt="image" src="https://github.com/user-attachments/assets/b44a3dd3-bab2-454e-bec1-e749580dfaa3" />


## What is this monstrosity?

RoLauncher is a custom Roblox launcher that I threw together because I can :P

It's basically Roblox but with extra steps and questionable life choices.

## ✨ Features (and I use that term loosely)

- **Account Switcher** - Switch between your army of Roblox accounts faster than you can say "why do I have this many accounts"
- **Game Shortcuts Per Account** - Make shortcut of your favorite games to each account because apparently we're optimizing our Roblox workflow now :P
- **It Launches** - Literally the bare minimum. It opens Roblox. Sometimes.
- **Auto-Updater** - Because who wants to manually update software in 2024?
- **Fast?** - Well, as fast as it can be, given the circumstances.

## 🐛 Known Issues (aka "It's not a bug, it's a feature")

**Short answer:** Yes, there are bugs.

**Long answer:** Oh boy, where do I start? This thing is held together with duct tape, prayers, and whatever I remembered from that one tutorial I watched at 3 AM. Expect:
- Things to break
- Things to not work
- Things to work but in a weird way
- Your computer to judge you silently

## 🚧 Roadmap (Things I'll probably add someday)

- More features (TBD when I figure out what else is needed)
- Bug fixes (lol)
- Making it actually stable (ambitious, I know)
- Maybe some proper error handling? Who knows!

## 🛠️ Installation & Building

### For Normal People
Just grab the latest release from the releases page and run it. Easy peasy.

### For the Smart Souls Who Want to Build It
```bash
# Install dependencies (you'll need uv and nodejs, obviously)
npm install  # or npm install
uv pip install -r pyproject.toml

# Development mode (hot reload and all that jazz)
npm run dev

# Build the whole thing
npm run build
```

Yeah, that's it. If it doesn't work, check if you have Python and Node.js installed. And maybe pray a little.

## 📝 License

MIT probably? I honestly just want people to use this if it helps them.

## 🔒 Security

**"But what about my account cookies?!"**

Relax. Your account cookies are safely encrypted. Like, properly encrypted. Unless you *really* want to decrypt them (and know what you're doing), they're locked up tighter than your high school locker.

So yeah, your accounts are safe. Probably safer than that time you logged into Roblox on your school computer.

## ⚠️ Disclaimer

This is a hobby project made by someone who just wanted to switch accounts faster. It's not affiliated with Roblox Corporation. Use at your own risk. If it breaks, you get to keep both pieces.

## 🤝 Contributing

PRs welcome! Especially if you know what you're doing because I certainly don't.

---

*Made with ☕ and questionable decision-making*
