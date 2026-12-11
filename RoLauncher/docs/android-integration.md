# How RoLauncher for Android connects to Roblox

RoLauncher is a **launcher**: it signs in to Roblox's web services, lets you browse experiences and live servers, and then hands the join over to the **official Roblox Android app** (`com.roblox.client`). The official engine does all gameplay: asset loading, rendering, physics, audio, networking, moderation and anti-cheat. RoLauncher contains no game engine, no fake servers or players, and no workaround for authentication.

## The options I investigated

| Approach | What it is | Verdict for RoLauncher on Android |
| :--- | :--- | :--- |
| **Deep-link hand-off** (used) | `Intent.ACTION_VIEW` with Roblox's documented direct-to-app link `roblox://placeId=…&gameInstanceId=…&accessCode=…&linkCode=…` or `roblox://userId=…` ([Roblox docs: deep linking](https://create.roblox.com/docs/production/promotion/deeplinking)), sent only to the `com.roblox.client` package | **Supported by Roblox.** The official client joins the real server with its own account and its own checks. |
| **Share links** (used) | `https://www.roblox.com/share?code=…&type=…` handed to the Roblox app, which verifies them itself | Supported. RoLauncher also resolves them itself first when you're signed in. |
| Desktop `roblox-player:` + auth ticket | What desktop RoLauncher uses to start `RobloxPlayerBeta.exe` signed in as the account chosen in the launcher | **Not available on Android.** The mobile app doesn't accept a launcher-supplied ticket. |
| Compatibility runtimes such as **Sober** | Sober (by the Vinegar team) runs the official **Android** Roblox client's native code on desktop Linux by supplying an Android-like runtime around it | Solves a Linux problem. On Android the official client already runs natively, so there's nothing to emulate. |
| Loading Roblox's APK or native libraries inside RoLauncher ("native APK execution") | Re-hosting Roblox's client in another app's process | **Not done.** Roblox doesn't support it, it breaks on every Roblox update, and it would sit on top of Roblox's anti-tamper protection. Hand-off gives the same native engine without any of this. |
| Reading the Roblox app's login | The Roblox app's session lives in its private Android app storage | **Impossible by design** (Android app sandbox), and it shouldn't be possible. Use Quick Sign-in (below) instead. |

## Accounts and sign-in

- **Login / Create account** open the real `roblox.com` page inside RoLauncher, at the top of `LoginActivity`. Your password goes to roblox.com only. RoLauncher stores the resulting session cookie encrypted, with a key held by Android Keystore, and excludes it from backups.
- **Already signed in to the Roblox app?** On the login page, tap **Quick Sign-in**. In the Roblox app, go to **Settings → Quick Log In** and enter the code. This is Roblox's own way to sign in a second device from an existing session.
- **Which account plays the game:** the one signed in to the **Roblox app**. A deep link has no account parameter. Switching accounts in RoLauncher changes what you browse: friends, favorites, recommendations, private servers and votes.

## What works, and how it was checked

"Live API" checks ran the Android build's Python backend against the live Roblox API from Linux, with only the Java phone calls stubbed. "Chromium" screenshots run the real UI on that live backend at Pixel 7 size.

| Feature | How | Checked |
| :--- | :--- | :--- |
| Experience search, thumbnails, icons, player counts, votes | games/thumbnails/search APIs on `roblox.com` (upstream backend) | Live API + Chromium screenshots |
| Open by **Place ID** or **Universe ID** | `apis.roblox.com/universes/v1/places/{id}/universe`, then the game page | Live API (Adopt Me: place `920587237` and universe `383310974`) |
| roblox.com game URLs, `?privateServerLinkCode=`, `roblox://placeId=…&gameInstanceId=…` | parsed by `games.resolve_link` | Live API |
| Share links `roblox.com/share?code=…` | resolved with `apis.roblox.com/sharelinks/v1/resolve-link` when signed in, otherwise handed to the Roblox app | Unsigned fallback only |
| Live **public server list**: player counts, ping, FPS, real job IDs | `games.roblox.com/v1/games/{placeId}/servers/Public` | Live API + Chromium screenshot |
| **Join a specific server** | `roblox://placeId=…&gameInstanceId=<job id>` | Link built from a real live job ID. Hand-off to a real Roblox app **not yet verified** |
| **Private servers** you can access | `games.roblox.com/v1/games/{placeId}/private-servers` (needs sign-in), joined with `accessCode`. Invite links join with `linkCode` | Needs a signed-in account: **not verified** |
| Join a friend | `roblox://userId=…` | Link format only |
| Share to RoLauncher | Android "Share" of any roblox.com link opens it in RoLauncher | Code path only |
| Roblox client detection | `PackageManager` lookup of `com.roblox.client` version. Missing → opens its Google Play page. Shown on the login screen and in the launch toast | Code path only |
| Updates | Google Play updates the Roblox app. If it's too old to join, the Roblox app itself asks to update | n/a |
| Errors | Login cancel and network errors appear on the login screen. Launch failures show on the "Launching Roblox…" overlay, which now always clears. Connection errors on the login page show a Retry screen | Chromium + code path |

### On an Android emulator (API 34, x86_64, no hardware acceleration)

The APK's self-test (`am start -n io.rolauncher.android/.MainActivity --ez selftest true`) passes inside the real app:

```
I python.stdout: RoLauncher: added Android stand-in for socket.if_indextoname
I python.stdout: RoLauncher: added Android stand-in for socket.if_nametoindex
I RoLauncher: RL-SELFTEST {"api": "Api", "fernet_keystore_roundtrip": true, "fernet_key_valid": true, "last_account": null, "db_path": "/data/user/0/io.rolauncher.android/files/RoLauncher/user_data.db", "msgpack": true, "deep_link_job": "roblox://placeId=1818&gameInstanceId=abc-123", "deep_link_follow": "roblox://userId=1", "base_url": "roblox.com", "roproxy_generator": "roblox.com", "temp_client_base_url": "roblox.com"}
```

The first emulator runs found two bugs that stopped the backend from starting on any phone. The Linux tests couldn't catch either one:

1. Python 3.13 on Android reports `sys.platform == "android"`, so trio 0.32 picked the wrong I/O backend, and Android's `socket` module lacks `if_indextoname` / `if_nametoindex`. `android_main._import_trio` imports trio with epoll and adds stand-ins that raise `OSError`, used only for IPv6 interface names.
2. `cffi` needs `libffi.so` from the separate `chaquopy-libffi` package, which `--no-deps` had skipped. It is now pinned.

Screen captures from that emulator image came back black, and its Google Play services crashed repeatedly, which took the app down with it until Play services was disabled. So there are no on-device screenshots.

## Not verified, and why

- **Real login on a phone, and joining a real multiplayer server.** I don't have an authorised Roblox account to test with, and I shouldn't ask anyone to send me credentials. The only emulator available ran without hardware acceleration, and its image has neither Google Play nor the Roblox app. GitHub Actions couldn't start this repo's emulator job because of a billing hold. There are **no gameplay screenshots**, and none will be made up.
- **How to verify on your phone** (needs USB debugging): install the APK, sign in, tap **Play** or a server, then run
  `adb logcat -s RoLauncher python.stdout python.stderr`. A successful hand-off logs `Handed off to Roblox <version>: roblox://placeId=…` (access and link codes are masked), then the Roblox app opens on its own join screen. Errors appear on the overlay and in that log.
