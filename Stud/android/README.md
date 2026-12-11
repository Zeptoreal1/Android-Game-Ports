# Stud for Android (unofficial port)

An Android port of [Stud](https://github.com/CatPieLeaf/Stud) by **CatPieLeaf**: Stud's look, welcome page, history, link handling, settings and translations, on a phone. Games open in the **official Roblox app**.

> Unofficial: not made or supported by CatPieLeaf, and not affiliated with Roblox Corporation. Report problems with this port here, not upstream.

| Welcome | History | Settings | About |
| :---: | :---: | :---: | :---: |
| ![Welcome](docs/screenshots/welcome.png) | ![History](docs/screenshots/history.png) | ![Settings](docs/screenshots/settings.png) | ![About](docs/screenshots/about.png) |

| Themes | Roblox | Opening a link without the Roblox app |
| :---: | :---: | :---: |
| ![Themes](docs/screenshots/themes.png) | ![Roblox](docs/screenshots/roblox.png) | ![Link](docs/screenshots/link.png) |

*All seven come from the debug APK on an Android 14 emulator (API 34, x86_64). That emulator's screen can't be captured from outside: `screencap` returns black. So the debug build drew each page into a PNG itself (`--es capture NAME`). The History page holds real lookups that this APK made through its own link path on that emulator. Jailbreak came from its game page link, Blox Fruits from its game page link, and Adopt Me from universe ID `383310974` plus a live public server's job ID. The emulator has no Roblox app, so the hand-off ends at "isn't installed".*

## How it works

Desktop Stud downloads Roblox's **macOS** client from Roblox and runs it on Linux with [Rosemary](https://github.com/microlift/rosemary). A phone needs none of that, because Roblox ships a native Android client: the Roblox app from Google Play. (Stud 1 ran that same Android client on Linux.) So on Android:

| You tap | What happens |
| :--- | :--- |
| **Roblox Player** | Opens the Roblox app. You're already signed in there, so Stud has no login of its own. Without the Roblox app, Google Play opens. |
| **Join** in History, or a place ID / link in the join box | Stud looks the game up on Roblox's public API (name, icon, place or universe ID), records it, then hands the Roblox app a documented deep link: `roblox://placeId=…`, with `&gameInstanceId=` for a specific server, `&linkCode=` for a private-server invite, or `&accessCode=`. |
| **Rejoin server** | The same, with the server's job ID from the link you joined with. |
| A Roblox link in any app, then **Share → Stud** (or **Open with Stud**) | Same as the join box. Share links (`roblox.com/share?code=…`) go to the Roblox app unchanged, since resolving them needs your account. |
| **Add to home screen** | Pins a home-screen shortcut, with the game's icon, that joins it in one tap. |

The Roblox app handles the game itself: sign-in, rendering, physics, sound, networking, anti-cheat and updates. Stud doesn't patch, inject into or read anything from it, which keeps upstream's rule: **"Not a modding tool."**

## What came over from desktop Stud

| Stud feature | On Android |
| :--- | :--- |
| Welcome page (cube, title, by-line, version, Discord, release notes, rotating quotes) | Yes, from Stud's own PNG and SVG artwork and quote list. Desktop-only jokes like "Press Alt+F4" are left out. |
| Grid theme: colours, 32 px grid, square buttons with a hard shadow, Archivo and JetBrains Mono | Yes, the values come from `ui/src/theme.h` / `theme.cpp`, and the fonts come from `ui/resources/fonts` |
| Themes: accent, grid on/off, corner radius | Yes (accent presets, not a free colour picker) |
| `roblox:` links open into the game | Yes, along with roblox.com game pages, private-server invites and shared text |
| History: games, servers, Rejoin server, Clear history | Yes, in Stud's `history.json` format |
| Time played and server region in History | **No.** Desktop Stud reads these from the client's logs, and the Roblox app keeps its logs private |
| Game shortcuts | Yes: home-screen shortcuts instead of desktop entries |
| Open Roblox Player directly, without the welcome page | Yes. Long-press the Stud icon for History or Settings |
| Translations | Brazilian Portuguese, Russian and Ukrainian, taken from Stud's `ui/i18n/*.ts` (`tools/import-translations.py`) |
| FastFlags, Customize, Roblox settings | **No.** They edit files inside the Roblox app, which Android keeps private without root |
| Graphics: Vulkan/OpenGL, upscaling, frame generation, VSync | **No.** The Roblox app draws its own frames |
| Roblox Studio | **No.** There's no Android Studio client. The button stays, dimmed, and says so |
| Discord Rich Presence, GameMode, MangoHud, system tray, Flatpak, AppImage updater | **No.** None of these exist on Android |
| Stud's own update check | Not yet. The welcome page's release-notes button opens upstream's release page |

## Checks

| Check | Result |
| :--- | :--- |
| Unit tests: link parsing, Stud's history format | 16 of 16 pass (`./gradlew testDebugUnitTest`) |
| Live Roblox API: place ID `920587237` → Adopt Me with icon and player count; universe ID `383310974` → the same game; an unknown ID → "no such place" | Passes with `STUD_LIVE_TESTS=1` |
| Debug and release APKs | Build locally: about 0.6 MB, no third-party libraries |
| On an Android 14 emulator | Every page opens. Links resolve against the live Roblox API and land in History with real names and icons. Without the Roblox app, the hand-off sends you to Google Play |
| On a real phone with the Roblox app: hand-off into a game | **Not verified.** No phone or Roblox account was available to the porter. The emulator has no Roblox app |

## Building

```sh
cd Stud/android
export ANDROID_HOME=/path/to/android-sdk
./gradlew assembleRelease          # app/build/outputs/apk/release/app-release.apk
./gradlew testDebugUnitTest        # STUD_LIVE_TESTS=1 adds the live API tests
```

Without `STUD_KEYSTORE`, `STUD_KEYSTORE_PASSWORD`, `STUD_KEY_ALIAS` and `STUD_KEY_PASSWORD`, the release APK is signed with the debug key. That's fine for testing, not for publishing. The version comes from upstream's `CMakeLists.txt`, so `2.1.0-android.1` means the first Android build of Stud 2.1.0.

`tools/make-images.py` rebuilds the pictures from `ui/resources` and `packaging/icons`. `tools/import-translations.py` rebuilds `values-*/strings.xml` from `ui/i18n`. Run both after updating upstream.

## Licence

Stud is free software under the **GNU Affero General Public License, version 3 or later**, with one additional permission ([LICENSE](../LICENSE), [LICENSE.exception](../LICENSE.exception)). This port is too, and its source is everything under `Stud/android`. Roblox is a trademark of Roblox Corporation. See upstream's [NOTICE.md](../NOTICE.md).
