# Rustudio Custom (Android)

A custom Android build of [rustudio](https://github.com/rustudio-org/rustudio), the GPL-3.0 Rust reimplementation of Roblox Studio. The upstream source is fetched at the commit pinned in [UPSTREAM](UPSTREAM) and changed only by the patches in [patches/](patches/), applied in filename order.

## Changes from upstream

| Patch | Change |
| :--- | :--- |
| `0001-custom-app-id-and-name.patch` | `build-apk.sh` takes `ANDROID_APP_ID` and renames the manifest package, so the app installs alongside the official Rustudio. Launcher label is "Rustudio Custom". |
| `0002-disable-official-updater.patch` | Turns off the in-app update check on Android. The official update feed serves the official APK, which can't install over this differently-signed app. |

## Building

Run the **Rustudio custom APK** workflow (Actions tab, manual). It builds `arm64-v8a` with Android SDK 35, NDK 27 and JDK 17 and uploads a private ZIP with the signed APK and `SHA256.txt`. Package ID: `io.zeptoreal.rustudio.custom`.

Signing: if the repository secrets `RUSTUDIO_KEYSTORE_B64` (base64 of a `.jks`), `RUSTUDIO_KEYSTORE_PASS` and `RUSTUDIO_KEY_ALIAS` are set, every build uses that key and updates in place. Without them each run makes a throwaway debug key, so uninstall the previous build before installing a new one.

Locally (with an Android SDK/NDK installed):

```sh
rustudio-custom/apply-patches.sh /tmp/rustudio
ANDROID_APP_ID=io.zeptoreal.rustudio.custom /tmp/rustudio/tools/android/build-apk.sh --arm64
```

## Adding a feature

1. `rustudio-custom/apply-patches.sh /tmp/rustudio && cd /tmp/rustudio`
2. Make the change, then `git diff > <repo>/rustudio-custom/patches/00NN-short-name.patch`.
3. Add a row to the table above and run the workflow.

To move to a newer upstream, change `SHA` in UPSTREAM and refresh any patch that no longer applies.

## License

Rustudio is GPL-3.0; this build and its patches are distributed under the same license. Upstream copyright, `LICENSE` and `CREDITS.md` are kept. Not affiliated with Roblox Corporation; Roblox Studio content is downloaded from Roblox's CDN on first launch, as upstream does.
